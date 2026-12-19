import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'protocol.dart';

enum ConnectionPhase {
  disconnected,
  connecting,
  connected,
  error,
}

/// Mutable controller input state held locally and serialized into 20-byte packets.
class ControllerInputState {
  int buttons = 0;
  int lx = 0;
  int ly = 0;
  int rx = 0;
  int ry = 0;
  int lt = 0;
  int rt = 0;

  void reset() {
    buttons = 0;
    lx = 0;
    ly = 0;
    rx = 0;
    ry = 0;
    lt = 0;
    rt = 0;
  }
}

/// Bridges Xbox-style rumble events to Android Vibrator via MethodChannel,
/// with graceful fallback to Flutter's built-in HapticFeedback.
class HapticsService {
  static const MethodChannel _channel = MethodChannel('com.pocketpad.app/haptics');
  static DateTime _lastRumbleAt = DateTime.fromMillisecondsSinceEpoch(0);

  static Future<void> rumble({required int large, required int small}) async {
    final l = large.clamp(0, 255);
    final s = small.clamp(0, 255);
    if (l == 0 && s == 0) {
      try {
        await _channel.invokeMethod<void>('cancel');
      } catch (_) {}
      return;
    }

    final now = DateTime.now();
    if (now.difference(_lastRumbleAt).inMilliseconds < 45) {
      return;
    }
    _lastRumbleAt = now;

    try {
      await _channel.invokeMethod<void>('rumble', <String, dynamic>{
        'large': l,
        'small': s,
        'durationMs': 110,
      });
    } catch (_) {
      final peak = l > s ? l : s;
      if (peak > 170) {
        await HapticFeedback.heavyImpact();
      } else if (peak > 80) {
        await HapticFeedback.mediumImpact();
      } else {
        await HapticFeedback.lightImpact();
      }
    }
  }

  static Future<void> tapFeedback({bool enabled = true}) async {
    if (!enabled) return;
    await HapticFeedback.selectionClick();
  }
}

/// Manages LAN UDP discovery (:55550), 60-120 Hz UDP input streaming + 20 Hz keepalive (:55551),
/// and WebSocket control/RTT/profile/rumble (:55552).
class PocketPadControllerClient extends ChangeNotifier {
  static const Duration minInputInterval = Duration(milliseconds: 8); // ~125 Hz cap
  static const Duration keepaliveInterval = Duration(milliseconds: 50); // 20 Hz keepalive
  static const Duration pingInterval = Duration(seconds: 1);

  static const String _prefsRecentHostsKey = 'pocketpad_recent_hosts_v1';
  static const String _prefsDeadzoneKey = 'pocketpad_deadzone_v1';
  static const String _prefsHapticsKey = 'pocketpad_haptics_v1';
  static const String _prefsTriggerDragKey = 'pocketpad_trigger_drag_v1';
  static const String _prefsDpadSwipeKey = 'pocketpad_dpad_swipe_v1';

  final ControllerInputState inputState = ControllerInputState();

  ConnectionPhase _phase = ConnectionPhase.disconnected;
  ConnectionPhase get phase => _phase;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  PocketPadHost? _connectedHost;
  PocketPadHost? get connectedHost => _connectedHost;

  List<PocketPadHost> _discoveredHosts = <PocketPadHost>[];
  List<PocketPadHost> get discoveredHosts => List.unmodifiable(_discoveredHosts);

  List<PocketPadHost> _recentHosts = <PocketPadHost>[];
  List<PocketPadHost> get recentHosts => List.unmodifiable(_recentHosts);

  bool _isScanning = false;
  bool get isScanning => _isScanning;

  double? _rttMs;
  double? get rttMs => _rttMs;

  String _activeProfile = 'xbox_default';
  String get activeProfile => _activeProfile;

  List<String> _availableProfiles = const <String>[
    'xbox_default',
    'kbm_fps',
    'kbm_platformer',
  ];
  List<String> get availableProfiles => List.unmodifiable(_availableProfiles);

  bool _vigembusAvailable = true;
  bool get vigembusAvailable => _vigembusAvailable;

  double _deadzone = 0.08;
  double get deadzone => _deadzone;

  bool _hapticsEnabled = true;
  bool get hapticsEnabled => _hapticsEnabled;

  bool _triggerAnalogDrag = true;
  bool get triggerAnalogDrag => _triggerAnalogDrag;

  bool _dpadSwipeMode = true;
  bool get dpadSwipeMode => _dpadSwipeMode;

  int _playerId = 0;
  int get playerId => _playerId;

  RawDatagramSocket? _udpSocket;
  InternetAddress? _targetAddress;
  int _targetUdpPort = PocketPadProtocol.defaultUdpPort;
  int _seq = 0;
  DateTime _lastSendAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _coalesceTimer;
  Timer? _keepaliveTimer;

  WebSocketChannel? _wsChannel;
  StreamSubscription<dynamic>? _wsSub;
  Timer? _wsAuthFallbackTimer;
  Timer? _pingTimer;
  bool _wsAuthenticated = false;
  bool _intentionalDisconnect = false;

  Future<void> initialize() async {
    await _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _deadzone = (prefs.getDouble(_prefsDeadzoneKey) ?? 0.08).clamp(0.0, 0.35);
      _hapticsEnabled = prefs.getBool(_prefsHapticsKey) ?? true;
      _triggerAnalogDrag = prefs.getBool(_prefsTriggerDragKey) ?? true;
      _dpadSwipeMode = prefs.getBool(_prefsDpadSwipeKey) ?? true;

      final rawRecent = prefs.getString(_prefsRecentHostsKey);
      if (rawRecent != null && rawRecent.isNotEmpty) {
        final decoded = jsonDecode(rawRecent);
        if (decoded is List) {
          final loaded = <PocketPadHost>[];
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              final host = PocketPadHost.tryFromStoredJson(item);
              if (host != null) loaded.add(host);
            }
          }
          loaded.sort((a, b) => b.lastConnectedMs.compareTo(a.lastConnectedMs));
          _recentHosts = loaded;
        }
      }
      notifyListeners();
    } catch (_) {
      // Ignore preference read errors on startup.
    }
  }

  Future<void> updateSettings({
    double? deadzone,
    bool? hapticsEnabled,
    bool? triggerAnalogDrag,
    bool? dpadSwipeMode,
  }) async {
    if (deadzone != null) {
      _deadzone = deadzone.clamp(0.0, 0.35);
    }
    if (hapticsEnabled != null) {
      _hapticsEnabled = hapticsEnabled;
    }
    if (triggerAnalogDrag != null) {
      _triggerAnalogDrag = triggerAnalogDrag;
    }
    if (dpadSwipeMode != null) {
      _dpadSwipeMode = dpadSwipeMode;
    }
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_prefsDeadzoneKey, _deadzone);
      await prefs.setBool(_prefsHapticsKey, _hapticsEnabled);
      await prefs.setBool(_prefsTriggerDragKey, _triggerAnalogDrag);
      await prefs.setBool(_prefsDpadSwipeKey, _dpadSwipeMode);
    } catch (_) {}
  }

  Future<void> _saveRecentHost(PocketPadHost host) async {
    final updated = host.copyWith(
      lastConnectedMs: DateTime.now().millisecondsSinceEpoch,
    );
    final next = <PocketPadHost>[
      updated,
      ..._recentHosts.where((h) => h.key != updated.key),
    ];
    if (next.length > 8) {
      next.removeRange(8, next.length);
    }
    _recentHosts = next;
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsRecentHostsKey,
        jsonEncode(next.map((h) => h.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> removeRecentHost(PocketPadHost host) async {
    _recentHosts = _recentHosts.where((h) => h.key != host.key).toList();
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsRecentHostsKey,
        jsonEncode(_recentHosts.map((h) => h.toJson()).toList()),
      );
    } catch (_) {}
  }

  /// Broadcasts "POCKETPAD_DISCOVER" on UDP :55550 and collects host replies.
  Future<void> discoverHosts({
    Duration timeout = const Duration(milliseconds: 1600),
  }) async {
    if (_isScanning) return;
    _isScanning = true;
    notifyListeners();

    final foundByKey = <String, PocketPadHost>{};
    RawDatagramSocket? socket;

    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;

      final payload = utf8.encode(PocketPadProtocol.discoverPayload);
      final targets = await _collectBroadcastTargets();

      socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        while (true) {
          final dg = socket?.receive();
          if (dg == null) break;
          final text = utf8.decode(dg.data, allowMalformed: true);
          final host = PocketPadHost.tryFromDiscoveryPayload(
            text,
            fallbackIp: dg.address.address,
          );
          if (host != null) {
            foundByKey[host.key] = host;
            _discoveredHosts = foundByKey.values.toList();
            notifyListeners();
          }
        }
      });

      void sendProbe() {
        for (final target in targets) {
          try {
            socket?.send(payload, target, PocketPadProtocol.discoveryPort);
          } catch (_) {}
        }
      }

      sendProbe();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      sendProbe();
      await Future<void>.delayed(const Duration(milliseconds: 500));
      sendProbe();

      final remaining = timeout - const Duration(milliseconds: 950);
      if (remaining > Duration.zero) {
        await Future<void>.delayed(remaining);
      }
    } catch (_) {
      // Discovery failure shouldn't crash UI; user can retry or connect manually.
    } finally {
      socket?.close();
      _discoveredHosts = foundByKey.values.toList();
      _isScanning = false;
      notifyListeners();
    }
  }

  Future<List<InternetAddress>> _collectBroadcastTargets() async {
    final seen = <String>{'255.255.255.255'};
    final targets = <InternetAddress>[InternetAddress('255.255.255.255')];

    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final octets = addr.address.split('.');
          if (octets.length == 4) {
            final subnetBroadcast = '${octets[0]}.${octets[1]}.${octets[2]}.255';
            if (seen.add(subnetBroadcast)) {
              targets.add(InternetAddress(subnetBroadcast));
            }
          }
        }
      }
    } catch (_) {}

    return targets;
  }

  /// Connects to a PocketPad host (UDP input stream + WebSocket control channel).
  Future<bool> connect(PocketPadHost host, {String deviceName = 'Android'}) async {
    await disconnect(sendReset: false);

    _intentionalDisconnect = false;
    _phase = ConnectionPhase.connecting;
    _errorMessage = null;
    _connectedHost = host;
    _rttMs = null;
    _wsAuthenticated = false;
    inputState.reset();
    notifyListeners();

    try {
      final parsedIp = InternetAddress.tryParse(host.ip);
      if (parsedIp != null && parsedIp.type == InternetAddressType.IPv4) {
        _targetAddress = parsedIp;
      } else {
        final resolvedAddresses = await InternetAddress.lookup(
          host.ip,
          type: InternetAddressType.IPv4,
        );
        if (resolvedAddresses.isEmpty) {
          throw SocketException('Could not resolve IPv4 host ${host.ip}');
        }
        _targetAddress = resolvedAddresses.first;
      }
      _targetUdpPort = host.udpPort;

      _udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _seq = 0;

      final wsUri = Uri(
        scheme: 'ws',
        host: host.ip,
        port: host.wsPort,
        path: '/ws',
        queryParameters: <String, String>{
          'role': 'phone',
          'token': host.token,
          'name': deviceName,
        },
      );

      final channel = WebSocketChannel.connect(wsUri);
      _wsChannel = channel;

      final authCompleter = Completer<bool>();

      _wsSub = channel.stream.listen(
        (dynamic raw) {
          _handleWsMessage(raw, authCompleter);
        },
        onError: (Object err) {
          if (!authCompleter.isCompleted) {
            authCompleter.complete(false);
          }
          if (!_intentionalDisconnect) {
            _handleConnectionLost('WebSocket error: $err');
          }
        },
        onDone: () {
          if (!authCompleter.isCompleted) {
            authCompleter.complete(false);
          }
          if (!_intentionalDisconnect) {
            _handleConnectionLost('Host disconnected');
          }
        },
      );

      await channel.ready.timeout(const Duration(seconds: 5));

      // If the server expects an explicit JSON auth frame instead of query-param auth,
      // send it after a brief grace window if auth_ok hasn't arrived yet.
      _wsAuthFallbackTimer = Timer(const Duration(milliseconds: 250), () {
        if (!_wsAuthenticated && _wsChannel != null) {
          _sendWsJson(<String, dynamic>{
            'type': 'auth',
            'role': 'phone',
            'token': host.token,
            'name': deviceName,
          });
        }
      });

      final authed = await authCompleter.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => false,
      );

      if (!authed) {
        final reason = _errorMessage ?? 'Authentication timed out or rejected';
        await disconnect(sendReset: false);
        _phase = ConnectionPhase.error;
        _errorMessage = reason;
        notifyListeners();
        return false;
      }

      _startUdpTimers();
      _startPingTimer();
      await _saveRecentHost(host);
      return true;
    } catch (e) {
      await disconnect(sendReset: false);
      _phase = ConnectionPhase.error;
      _errorMessage = 'Connection failed: $e';
      notifyListeners();
      return false;
    }
  }

  void _handleWsMessage(dynamic raw, Completer<bool> authCompleter) {
    if (raw is! String) return;
    Map<String, dynamic> msg;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      msg = decoded;
    } catch (_) {
      return;
    }

    switch (msg['type']) {
      case 'auth_ok':
        _wsAuthenticated = true;
        _wsAuthFallbackTimer?.cancel();
        _activeProfile = (msg['active_profile'] as String?) ?? _activeProfile;
        if (msg['profiles'] is List) {
          _availableProfiles = (msg['profiles'] as List)
              .whereType<String>()
              .toList(growable: false);
        }
        _vigembusAvailable = (msg['vigembus_available'] as bool?) ?? true;
        _phase = ConnectionPhase.connected;
        _errorMessage = null;
        if (!authCompleter.isCompleted) {
          authCompleter.complete(true);
        }
        notifyListeners();
        break;

      case 'auth_error':
        _errorMessage = 'Pairing rejected (${msg['error'] ?? 'invalid_token'})';
        if (!authCompleter.isCompleted) {
          authCompleter.complete(false);
        }
        notifyListeners();
        break;

      case 'pong':
        final ts = (msg['ts'] as num?)?.toInt();
        if (ts != null) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final measured = (nowMs - ts).toDouble().clamp(0.0, 9999.0);
          _rttMs = measured;
          _sendWsJson(<String, dynamic>{
            'type': 'rtt',
            'rtt_ms': double.parse(measured.toStringAsFixed(1)),
          });
          notifyListeners();
        }
        break;

      case 'profile_changed':
        final next = msg['active_profile'] as String?;
        if (next != null && next.isNotEmpty) {
          _activeProfile = next;
          notifyListeners();
        }
        break;

      case 'rumble':
        if (_hapticsEnabled) {
          final large = (msg['large'] as num?)?.toInt() ?? 0;
          final small = (msg['small'] as num?)?.toInt() ?? 0;
          unawaited(HapticsService.rumble(large: large, small: small));
        }
        break;
    }
  }

  void _startUdpTimers() {
    _keepaliveTimer?.cancel();
    _keepaliveTimer = Timer.periodic(keepaliveInterval, (_) {
      final elapsed = DateTime.now().difference(_lastSendAt);
      if (elapsed >= keepaliveInterval) {
        _sendUdpPacket(flags: PocketPadFlags.keepalive);
      }
    });
    // Send initial neutral packet immediately so host registers live input right away.
    _sendUdpPacket(flags: PocketPadFlags.keepalive);
  }

  void _startPingTimer() {
    _pingTimer?.cancel();
    _sendPing();
    _pingTimer = Timer.periodic(pingInterval, (_) => _sendPing());
  }

  void _sendPing() {
    if (_phase != ConnectionPhase.connected) return;
    _sendWsJson(<String, dynamic>{
      'type': 'ping',
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  void setProfile(String profileName) {
    if (_phase != ConnectionPhase.connected) return;
    _sendWsJson(<String, dynamic>{
      'type': 'set_profile',
      'profile': profileName,
    });
  }

  void setPlayerId(int id) {
    _playerId = id.clamp(0, 3);
    _scheduleOrSendInput();
  }

  void setButton(int mask, bool pressed) {
    final next = pressed
        ? (inputState.buttons | mask)
        : (inputState.buttons & ~mask);
    if (next == inputState.buttons) return;
    inputState.buttons = next;
    _scheduleOrSendInput(urgent: true);
  }

  void setAbxy({
    required bool a,
    required bool b,
    required bool x,
    required bool y,
  }) {
    const abxyMask = PocketPadButtons.a |
        PocketPadButtons.b |
        PocketPadButtons.x |
        PocketPadButtons.y;
    var bits = 0;
    if (a) bits |= PocketPadButtons.a;
    if (b) bits |= PocketPadButtons.b;
    if (x) bits |= PocketPadButtons.x;
    if (y) bits |= PocketPadButtons.y;

    final next = (inputState.buttons & ~abxyMask) | bits;
    if (next == inputState.buttons) return;
    inputState.buttons = next;
    _scheduleOrSendInput(urgent: true);
  }

  void setDpad({
    required bool up,
    required bool down,
    required bool left,
    required bool right,
  }) {
    const dpadMask = PocketPadButtons.dUp |
        PocketPadButtons.dDown |
        PocketPadButtons.dLeft |
        PocketPadButtons.dRight;
    var bits = 0;
    if (up) bits |= PocketPadButtons.dUp;
    if (down) bits |= PocketPadButtons.dDown;
    if (left) bits |= PocketPadButtons.dLeft;
    if (right) bits |= PocketPadButtons.dRight;

    final next = (inputState.buttons & ~dpadMask) | bits;
    if (next == inputState.buttons) return;
    inputState.buttons = next;
    _scheduleOrSendInput(urgent: true);
  }

  void setLeftStick(double normX, double normY) {
    final nextLx = PocketPadProtocol.normToInt16(normX);
    final nextLy = PocketPadProtocol.normToInt16(normY);
    if (nextLx == inputState.lx && nextLy == inputState.ly) return;
    inputState.lx = nextLx;
    inputState.ly = nextLy;
    _scheduleOrSendInput(urgent: nextLx == 0 && nextLy == 0);
  }

  void setRightStick(double normX, double normY) {
    final nextRx = PocketPadProtocol.normToInt16(normX);
    final nextRy = PocketPadProtocol.normToInt16(normY);
    if (nextRx == inputState.rx && nextRy == inputState.ry) return;
    inputState.rx = nextRx;
    inputState.ry = nextRy;
    _scheduleOrSendInput(urgent: nextRx == 0 && nextRy == 0);
  }

  void setLeftTrigger(double normValue) {
    final nextLt = PocketPadProtocol.normToUint8(normValue);
    if (nextLt == inputState.lt) return;
    inputState.lt = nextLt;
    _scheduleOrSendInput(urgent: nextLt == 0);
  }

  void setRightTrigger(double normValue) {
    final nextRt = PocketPadProtocol.normToUint8(normValue);
    if (nextRt == inputState.rt) return;
    inputState.rt = nextRt;
    _scheduleOrSendInput(urgent: nextRt == 0);
  }

  /// Immediately clears local input state and sends `flags = reset_all (0x01)` packets.
  void sendResetAll() {
    _coalesceTimer?.cancel();
    _coalesceTimer = null;
    inputState.reset();
    if (_udpSocket != null && _targetAddress != null) {
      _sendUdpPacket(flags: PocketPadFlags.resetAll);
      _sendUdpPacket(flags: PocketPadFlags.resetAll);
    }
  }

  void _scheduleOrSendInput({bool urgent = false}) {
    if (_udpSocket == null || _targetAddress == null) return;
    final elapsed = DateTime.now().difference(_lastSendAt);
    if (urgent || elapsed >= minInputInterval) {
      _coalesceTimer?.cancel();
      _coalesceTimer = null;
      _sendUdpPacket(flags: PocketPadFlags.none);
    } else if (_coalesceTimer == null) {
      final delay = minInputInterval - elapsed;
      _coalesceTimer = Timer(delay, () {
        _coalesceTimer = null;
        _sendUdpPacket(flags: PocketPadFlags.none);
      });
    }
  }

  void _sendUdpPacket({required int flags}) {
    final socket = _udpSocket;
    final addr = _targetAddress;
    if (socket == null || addr == null) return;

    _seq = (_seq + 1) & 0xFFFFFFFF;
    final packet = PocketPadPacket(
      seq: _seq,
      playerId: _playerId,
      buttons: inputState.buttons,
      lx: inputState.lx,
      ly: inputState.ly,
      rx: inputState.rx,
      ry: inputState.ry,
      lt: inputState.lt,
      rt: inputState.rt,
      flags: flags,
    );

    try {
      socket.send(packet.encode(), addr, _targetUdpPort);
      _lastSendAt = DateTime.now();
    } catch (_) {}
  }

  void _sendWsJson(Map<String, dynamic> payload) {
    try {
      _wsChannel?.sink.add(jsonEncode(payload));
    } catch (_) {}
  }

  void _handleConnectionLost(String reason) {
    _cleanupTransport(sendReset: true);
    _phase = ConnectionPhase.error;
    _errorMessage = reason;
    notifyListeners();
  }

  Future<void> disconnect({bool sendReset = true}) async {
    _intentionalDisconnect = true;
    _cleanupTransport(sendReset: sendReset);
    _phase = ConnectionPhase.disconnected;
    _errorMessage = null;
    _connectedHost = null;
    _rttMs = null;
    notifyListeners();
  }

  void _cleanupTransport({required bool sendReset}) {
    _coalesceTimer?.cancel();
    _coalesceTimer = null;
    _keepaliveTimer?.cancel();
    _keepaliveTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    _wsAuthFallbackTimer?.cancel();
    _wsAuthFallbackTimer = null;

    if (sendReset && _udpSocket != null && _targetAddress != null) {
      inputState.reset();
      _sendUdpPacket(flags: PocketPadFlags.resetAll);
      _sendUdpPacket(flags: PocketPadFlags.resetAll);
    }

    _udpSocket?.close();
    _udpSocket = null;
    _targetAddress = null;

    unawaited(_wsSub?.cancel());
    _wsSub = null;
    try {
      unawaited(_wsChannel?.sink.close());
    } catch (_) {}
    _wsChannel = null;
    _wsAuthenticated = false;
  }

  @override
  void dispose() {
    _cleanupTransport(sendReset: true);
    super.dispose();
  }
}
