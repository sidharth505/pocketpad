import 'dart:convert';
import 'dart:typed_data';

/// Default network ports and discovery payload defined in PROTOCOL.md.
class PocketPadProtocol {
  PocketPadProtocol._();

  static const int version = 1;
  static const int discoveryPort = 55550;
  static const int defaultUdpPort = 55551;
  static const int defaultWsPort = 55552;
  static const String discoverPayload = 'POCKETPAD_DISCOVER';
  static const int packetLength = 20;
  static const int magicByte0 = 0x50; // 'P'
  static const int magicByte1 = 0x50; // 'P'

  /// Converts a normalized stick axis in [-1.0, 1.0] to signed int16 [-32768, 32767].
  static int normToInt16(double value) {
    final clamped = value.clamp(-1.0, 1.0);
    if (clamped >= 0.0) {
      return (clamped * 32767.0).round().clamp(0, 32767);
    }
    return (clamped * 32768.0).round().clamp(-32768, 0);
  }

  /// Converts a normalized trigger value in [0.0, 1.0] to uint8 [0, 255].
  static int normToUint8(double value) {
    return (value.clamp(0.0, 1.0) * 255.0).round().clamp(0, 255);
  }
}

/// 16-bit button bitmask constants matching PROTOCOL.md section 3.
class PocketPadButtons {
  PocketPadButtons._();

  static const int a = 1 << 0; // 0x0001
  static const int b = 1 << 1; // 0x0002
  static const int x = 1 << 2; // 0x0004
  static const int y = 1 << 3; // 0x0008
  static const int lb = 1 << 4; // 0x0010
  static const int rb = 1 << 5; // 0x0020
  static const int back = 1 << 6; // 0x0040
  static const int start = 1 << 7; // 0x0080
  static const int l3 = 1 << 8; // 0x0100
  static const int r3 = 1 << 9; // 0x0200
  static const int dUp = 1 << 10; // 0x0400
  static const int dDown = 1 << 11; // 0x0800
  static const int dLeft = 1 << 12; // 0x1000
  static const int dRight = 1 << 13; // 0x2000
  static const int guide = 1 << 14; // 0x4000
  static const int reserved = 1 << 15; // 0x8000
}

/// 8-bit packet flags bitmask matching PROTOCOL.md section 3.
class PocketPadFlags {
  PocketPadFlags._();

  static const int none = 0x00;
  static const int resetAll = 0x01;
  static const int keepalive = 0x02;
}

/// Immutable representation of the 20-byte Little-Endian UDP input packet
/// matching Python `struct` format `"<2sIBHhhhhBBB"`.
class PocketPadPacket {
  const PocketPadPacket({
    required this.seq,
    this.playerId = 0,
    this.buttons = 0,
    this.lx = 0,
    this.ly = 0,
    this.rx = 0,
    this.ry = 0,
    this.lt = 0,
    this.rt = 0,
    this.flags = PocketPadFlags.none,
  });

  final int seq;
  final int playerId;
  final int buttons;
  final int lx;
  final int ly;
  final int rx;
  final int ry;
  final int lt;
  final int rt;
  final int flags;

  /// Encodes this packet into an exact 20-byte Little-Endian buffer.
  Uint8List encode() {
    final data = ByteData(PocketPadProtocol.packetLength);
    data.setUint8(0, PocketPadProtocol.magicByte0);
    data.setUint8(1, PocketPadProtocol.magicByte1);
    data.setUint32(2, seq & 0xFFFFFFFF, Endian.little);
    data.setUint8(6, playerId.clamp(0, 3));
    data.setUint16(7, buttons & 0xFFFF, Endian.little);
    data.setInt16(9, lx.clamp(-32768, 32767), Endian.little);
    data.setInt16(11, ly.clamp(-32768, 32767), Endian.little);
    data.setInt16(13, rx.clamp(-32768, 32767), Endian.little);
    data.setInt16(15, ry.clamp(-32768, 32767), Endian.little);
    data.setUint8(17, lt.clamp(0, 255));
    data.setUint8(18, rt.clamp(0, 255));
    data.setUint8(19, flags & 0xFF);
    return data.buffer.asUint8List();
  }

  /// Decodes a 20-byte Little-Endian packet buffer; throws [FormatException] if invalid.
  factory PocketPadPacket.decode(Uint8List bytes) {
    if (bytes.length != PocketPadProtocol.packetLength) {
      throw FormatException(
        'Expected ${PocketPadProtocol.packetLength} bytes, got ${bytes.length}',
      );
    }
    final data = ByteData.sublistView(bytes);
    if (data.getUint8(0) != PocketPadProtocol.magicByte0 ||
        data.getUint8(1) != PocketPadProtocol.magicByte1) {
      throw const FormatException('Invalid magic header (expected "PP")');
    }
    return PocketPadPacket(
      seq: data.getUint32(2, Endian.little),
      playerId: data.getUint8(6),
      buttons: data.getUint16(7, Endian.little),
      lx: data.getInt16(9, Endian.little),
      ly: data.getInt16(11, Endian.little),
      rx: data.getInt16(13, Endian.little),
      ry: data.getInt16(15, Endian.little),
      lt: data.getUint8(17),
      rt: data.getUint8(18),
      flags: data.getUint8(19),
    );
  }
}

/// Host metadata discovered via UDP :55550, scanned via QR, or saved locally.
class PocketPadHost {
  const PocketPadHost({
    required this.name,
    required this.ip,
    required this.udpPort,
    required this.wsPort,
    required this.token,
    this.version = PocketPadProtocol.version,
    this.lastConnectedMs = 0,
  });

  final String name;
  final String ip;
  final int udpPort;
  final int wsPort;
  final String token;
  final int version;
  final int lastConnectedMs;

  String get key => '$ip:$udpPort:$wsPort';

  PocketPadHost copyWith({
    String? name,
    String? ip,
    int? udpPort,
    int? wsPort,
    String? token,
    int? version,
    int? lastConnectedMs,
  }) {
    return PocketPadHost(
      name: name ?? this.name,
      ip: ip ?? this.ip,
      udpPort: udpPort ?? this.udpPort,
      wsPort: wsPort ?? this.wsPort,
      token: token ?? this.token,
      version: version ?? this.version,
      lastConnectedMs: lastConnectedMs ?? this.lastConnectedMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'ip': ip,
        'udpPort': udpPort,
        'wsPort': wsPort,
        'token': token,
        'version': version,
        'lastConnectedMs': lastConnectedMs,
      };

  static PocketPadHost? tryFromDiscoveryPayload(
    String rawJson, {
    String? fallbackIp,
  }) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['app'] != 'PocketPad') return null;

      final ip = (decoded['ip'] as String?)?.trim();
      final resolvedIp = (ip != null && ip.isNotEmpty) ? ip : (fallbackIp ?? '');
      if (resolvedIp.isEmpty) return null;

      return PocketPadHost(
        name: (decoded['name'] as String?)?.trim().isNotEmpty == true
            ? (decoded['name'] as String).trim()
            : resolvedIp,
        ip: resolvedIp,
        udpPort: (decoded['udpPort'] as num?)?.toInt() ??
            PocketPadProtocol.defaultUdpPort,
        wsPort: (decoded['wsPort'] as num?)?.toInt() ??
            PocketPadProtocol.defaultWsPort,
        token: (decoded['token'] as String?)?.trim() ?? '',
        version: (decoded['version'] as num?)?.toInt() ??
            PocketPadProtocol.version,
      );
    } catch (_) {
      return null;
    }
  }

  static PocketPadHost? tryFromStoredJson(Map<String, dynamic> json) {
    final ip = (json['ip'] as String?)?.trim();
    if (ip == null || ip.isEmpty) return null;
    return PocketPadHost(
      name: (json['name'] as String?)?.trim().isNotEmpty == true
          ? (json['name'] as String).trim()
          : ip,
      ip: ip,
      udpPort: (json['udpPort'] as num?)?.toInt() ??
          PocketPadProtocol.defaultUdpPort,
      wsPort: (json['wsPort'] as num?)?.toInt() ??
          PocketPadProtocol.defaultWsPort,
      token: (json['token'] as String?)?.trim() ?? '',
      version: (json['version'] as num?)?.toInt() ?? PocketPadProtocol.version,
      lastConnectedMs: (json['lastConnectedMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Parses pairing URIs of format: `pocketpad://<ip>:<udpPort>:<wsPort>:<token>`.
class PairingUri {
  PairingUri._();

  static PocketPadHost? parse(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.toLowerCase().startsWith('pocketpad://')) {
      return null;
    }
    final rest = trimmed.substring('pocketpad://'.length);
    final parts = rest.split(':');
    if (parts.length != 4) {
      return null;
    }
    final ip = parts[0].trim();
    final udpPort = int.tryParse(parts[1].trim());
    final wsPort = int.tryParse(parts[2].trim());
    final token = parts[3].trim();

    if (ip.isEmpty ||
        udpPort == null ||
        udpPort <= 0 ||
        udpPort > 65535 ||
        wsPort == null ||
        wsPort <= 0 ||
        wsPort > 65535 ||
        token.isEmpty) {
      return null;
    }

    return PocketPadHost(
      name: ip,
      ip: ip,
      udpPort: udpPort,
      wsPort: wsPort,
      token: token,
    );
  }
}
