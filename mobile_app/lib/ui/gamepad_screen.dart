import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../net/controller_client.dart';
import '../net/protocol.dart';
import 'widgets/abxy_cluster.dart';
import 'widgets/analog_stick.dart';
import 'widgets/dpad_widget.dart';
import 'widgets/trigger_bumper.dart';

class GamepadScreen extends StatefulWidget {
  const GamepadScreen({super.key, required this.client});

  final PocketPadControllerClient client;

  @override
  State<GamepadScreen> createState() => _GamepadScreenState();
}

class _GamepadScreenState extends State<GamepadScreen>
    with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final Set<int> _backPointers = <int>{};
  final Set<int> _startPointers = <int>{};
  final Set<int> _guidePointers = <int>{};
  final Set<int> _l3Pointers = <int>{};
  final Set<int> _r3Pointers = <int>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
    unawaited(WakelockPlus.enable());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (_backPointers.isNotEmpty ||
          _startPointers.isNotEmpty ||
          _guidePointers.isNotEmpty ||
          _l3Pointers.isNotEmpty ||
          _r3Pointers.isNotEmpty) {
        setState(() {
          _backPointers.clear();
          _startPointers.clear();
          _guidePointers.clear();
          _l3Pointers.clear();
          _r3Pointers.clear();
        });
      }
      widget.client.sendResetAll();
    } else if (state == AppLifecycleState.resumed) {
      unawaited(
        SystemChrome.setPreferredOrientations(<DeviceOrientation>[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(WakelockPlus.disable());
    unawaited(SystemChrome.setPreferredOrientations(DeviceOrientation.values));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  Future<void> _disconnectAndExit() async {
    await widget.client.disconnect(sendReset: true);
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  String _profileLabel(String profileName) {
    switch (profileName) {
      case 'xbox_default':
        return 'Xbox 360';
      case 'kbm_fps':
        return 'KBM FPS';
      case 'kbm_platformer':
        return 'KBM Plat';
      default:
        return profileName;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_disconnectAndExit());
        }
      },
      child: ListenableBuilder(
        listenable: widget.client,
        builder: (context, _) {
          final client = widget.client;
          return Scaffold(
            key: _scaffoldKey,
            backgroundColor: const Color(0xFF080C14),
            endDrawer: _buildSettingsDrawer(client),
            body: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.maxWidth;
                  final h = constraints.maxHeight;
                  final stickSize = math.min(h * 0.42, w * 0.19).clamp(112.0, 158.0);
                  final dpadSize = math.min(h * 0.36, w * 0.17).clamp(98.0, 140.0);
                  final abxySize = math.min(h * 0.44, w * 0.20).clamp(118.0, 166.0);
                  final shoulderW = (w * 0.11).clamp(74.0, 108.0);

                  return Stack(
                    children: <Widget>[
                      // Subtle controller deck backdrop
                      const Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: Alignment.center,
                              radius: 1.1,
                              colors: <Color>[
                                Color(0xFF101829),
                                Color(0xFF070B12),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        child: Column(
                          children: <Widget>[
                            // Top Shoulder & Center HUD Row
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: <Widget>[
                                TriggerButton(
                                  label: 'LT',
                                  width: shoulderW,
                                  height: 48,
                                  analogDragEnabled: client.triggerAnalogDrag,
                                  hapticsEnabled: client.hapticsEnabled,
                                  onChanged: client.setLeftTrigger,
                                ),
                                const SizedBox(width: 8),
                                BumperButton(
                                  label: 'LB',
                                  width: shoulderW * 0.88,
                                  height: 40,
                                  hapticsEnabled: client.hapticsEnabled,
                                  onChanged: (v) =>
                                      client.setButton(PocketPadButtons.lb, v),
                                ),
                                const Spacer(),
                                _buildHudPill(client),
                                const Spacer(),
                                BumperButton(
                                  label: 'RB',
                                  width: shoulderW * 0.88,
                                  height: 40,
                                  hapticsEnabled: client.hapticsEnabled,
                                  accentColor: const Color(0xFF22C55E),
                                  onChanged: (v) =>
                                      client.setButton(PocketPadButtons.rb, v),
                                ),
                                const SizedBox(width: 8),
                                TriggerButton(
                                  label: 'RT',
                                  width: shoulderW,
                                  height: 48,
                                  analogDragEnabled: client.triggerAnalogDrag,
                                  hapticsEnabled: client.hapticsEnabled,
                                  accentColor: const Color(0xFFEC4899),
                                  onChanged: client.setRightTrigger,
                                ),
                              ],
                            ),
                            if (!client.vigembusAvailable &&
                                client.activeProfile == 'xbox_default')
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF78350F).withOpacity(0.55),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    'PC ViGEmBus driver missing — switch to KBM profile or install ViGEmBus on PC',
                                    style: TextStyle(
                                      color: Color(0xFFFDE68A),
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            // Main Ergonomic Xbox Layout
                            Expanded(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: <Widget>[
                                  // LEFT HAND: Upper-Left Stick (+L3), Lower-Inner D-Pad
                                  Expanded(
                                    flex: 4,
                                    child: Stack(
                                      children: <Widget>[
                                        Positioned(
                                          left: 4,
                                          top: 6,
                                          child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            children: <Widget>[
                                              AnalogStick(
                                                label: 'L',
                                                size: stickSize,
                                                deadzone: client.deadzone,
                                                hapticsEnabled:
                                                    client.hapticsEnabled,
                                                accentColor:
                                                    const Color(0xFF38BDF8),
                                                onChanged: client.setLeftStick,
                                              ),
                                              const SizedBox(width: 6),
                                              _buildStickClickButton(
                                                label: 'L3',
                                                pointers: _l3Pointers,
                                                mask: PocketPadButtons.l3,
                                                client: client,
                                              ),
                                            ],
                                          ),
                                        ),
                                        Positioned(
                                          right: 8,
                                          bottom: 4,
                                          child: DpadWidget(
                                            size: dpadSize,
                                            swipeMode: client.dpadSwipeMode,
                                            hapticsEnabled:
                                                client.hapticsEnabled,
                                            onChanged: client.setDpad,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  // CENTER: Back, Guide, Start
                                  SizedBox(
                                    width: (w * 0.16).clamp(112.0, 160.0),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: <Widget>[
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceEvenly,
                                          children: <Widget>[
                                            _buildMiniButton(
                                              label: 'BACK',
                                              icon: Icons.layers_outlined,
                                              pointers: _backPointers,
                                              mask: PocketPadButtons.back,
                                              client: client,
                                            ),
                                            _buildMiniButton(
                                              label: 'START',
                                              icon: Icons.menu_rounded,
                                              pointers: _startPointers,
                                              mask: PocketPadButtons.start,
                                              client: client,
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 18),
                                        _buildGuideButton(client),
                                      ],
                                    ),
                                  ),
                                  // RIGHT HAND: Upper-Right ABXY, Lower-Inner Right Stick (+R3)
                                  Expanded(
                                    flex: 4,
                                    child: Stack(
                                      children: <Widget>[
                                        Positioned(
                                          right: 4,
                                          top: 4,
                                          child: AbxyCluster(
                                            size: abxySize,
                                            hapticsEnabled:
                                                client.hapticsEnabled,
                                            onChanged: client.setAbxy,
                                          ),
                                        ),
                                        Positioned(
                                          left: 8,
                                          bottom: 4,
                                          child: Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.end,
                                            children: <Widget>[
                                              _buildStickClickButton(
                                                label: 'R3',
                                                pointers: _r3Pointers,
                                                mask: PocketPadButtons.r3,
                                                client: client,
                                              ),
                                              const SizedBox(width: 6),
                                              AnalogStick(
                                                label: 'R',
                                                size: stickSize,
                                                deadzone: client.deadzone,
                                                hapticsEnabled:
                                                    client.hapticsEnabled,
                                                accentColor:
                                                    const Color(0xFFA855F7),
                                                onChanged: client.setRightStick,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (client.phase == ConnectionPhase.error)
                        _buildDisconnectedOverlay(client),
                    ],
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildHudPill(PocketPadControllerClient client) {
    final rtt = client.rttMs;
    final pingText = rtt != null ? '${rtt.round()} ms' : '-- ms';
    final pingColor = rtt == null
        ? const Color(0xFF94A3B8)
        : (rtt < 20
            ? const Color(0xFF22C55E)
            : (rtt < 55 ? const Color(0xFFEAB308) : const Color(0xFFEF4444)));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFF111827).withOpacity(0.92),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF27344A)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: client.phase == ConnectionPhase.connected
                  ? pingColor
                  : const Color(0xFFEF4444),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            pingText,
            style: TextStyle(
              color: pingColor,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 10),
          Container(width: 1, height: 16, color: const Color(0xFF2B374E)),
          const SizedBox(width: 8),
          PopupMenuButton<String>(
            tooltip: 'Switch Mode / Profile',
            color: const Color(0xFF151E30),
            onSelected: client.setProfile,
            itemBuilder: (_) => client.availableProfiles
                .map(
                  (p) => PopupMenuItem<String>(
                    value: p,
                    child: Row(
                      children: <Widget>[
                        Icon(
                          p == client.activeProfile
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 16,
                          color: p == client.activeProfile
                              ? const Color(0xFF38BDF8)
                              : const Color(0xFF64748B),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _profileLabel(p),
                          style: const TextStyle(fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(
                  Icons.tune_rounded,
                  size: 14,
                  color: Color(0xFF38BDF8),
                ),
                const SizedBox(width: 5),
                Text(
                  _profileLabel(client.activeProfile),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Icon(
                  Icons.arrow_drop_down_rounded,
                  size: 16,
                  color: Color(0xFF94A3B8),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          InkWell(
            onTap: () => _scaffoldKey.currentState?.openEndDrawer(),
            borderRadius: BorderRadius.circular(14),
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(
                Icons.settings_rounded,
                size: 17,
                color: Color(0xFFCBD5E1),
              ),
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: _disconnectAndExit,
            borderRadius: BorderRadius.circular(14),
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(
                Icons.power_settings_new_rounded,
                size: 17,
                color: Color(0xFFF87171),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStickClickButton({
    required String label,
    required Set<int> pointers,
    required int mask,
    required PocketPadControllerClient client,
  }) {
    final pressed = pointers.isNotEmpty;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        final wasEmpty = pointers.isEmpty;
        pointers.add(e.pointer);
        if (wasEmpty) {
          if (client.hapticsEnabled) HapticFeedback.selectionClick();
          setState(() {});
          client.setButton(mask, true);
        }
      },
      onPointerUp: (e) {
        if (pointers.remove(e.pointer) && pointers.isEmpty) {
          setState(() {});
          client.setButton(mask, false);
        }
      },
      onPointerCancel: (e) {
        if (pointers.remove(e.pointer) && pointers.isEmpty) {
          setState(() {});
          client.setButton(mask, false);
        }
      },
      child: Container(
        width: 34,
        height: 26,
        decoration: BoxDecoration(
          color: pressed
              ? const Color(0xFF38BDF8).withOpacity(0.35)
              : const Color(0xFF172033),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: pressed ? const Color(0xFF38BDF8) : const Color(0xFF334155),
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: pressed ? Colors.white : const Color(0xFF94A3B8),
            fontSize: 10,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }

  Widget _buildMiniButton({
    required String label,
    required IconData icon,
    required Set<int> pointers,
    required int mask,
    required PocketPadControllerClient client,
  }) {
    final pressed = pointers.isNotEmpty;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        final wasEmpty = pointers.isEmpty;
        pointers.add(e.pointer);
        if (wasEmpty) {
          if (client.hapticsEnabled) HapticFeedback.selectionClick();
          setState(() {});
          client.setButton(mask, true);
        }
      },
      onPointerUp: (e) {
        if (pointers.remove(e.pointer) && pointers.isEmpty) {
          setState(() {});
          client.setButton(mask, false);
        }
      },
      onPointerCancel: (e) {
        if (pointers.remove(e.pointer) && pointers.isEmpty) {
          setState(() {});
          client.setButton(mask, false);
        }
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 38,
            height: 30,
            decoration: BoxDecoration(
              color: pressed
                  ? const Color(0xFF38BDF8).withOpacity(0.32)
                  : const Color(0xFF151E30),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: pressed
                    ? const Color(0xFF38BDF8)
                    : const Color(0xFF334155),
              ),
            ),
            child: Icon(
              icon,
              size: 16,
              color: pressed ? Colors.white : const Color(0xFF94A3B8),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(
              color: Color(0xFF64748B),
              fontSize: 9,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGuideButton(PocketPadControllerClient client) {
    final pressed = _guidePointers.isNotEmpty;
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) {
        final wasEmpty = _guidePointers.isEmpty;
        _guidePointers.add(e.pointer);
        if (wasEmpty) {
          if (client.hapticsEnabled) HapticFeedback.mediumImpact();
          setState(() {});
          client.setButton(PocketPadButtons.guide, true);
        }
      },
      onPointerUp: (e) {
        if (_guidePointers.remove(e.pointer) && _guidePointers.isEmpty) {
          setState(() {});
          client.setButton(PocketPadButtons.guide, false);
        }
      },
      onPointerCancel: (e) {
        if (_guidePointers.remove(e.pointer) && _guidePointers.isEmpty) {
          setState(() {});
          client.setButton(PocketPadButtons.guide, false);
        }
      },
      child: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: pressed
                ? const <Color>[Color(0xFF38BDF8), Color(0xFF0284C7)]
                : const <Color>[Color(0xFF1E293B), Color(0xFF0F172A)],
          ),
          border: Border.all(
            color: pressed ? Colors.white : const Color(0xFF38BDF8),
            width: 1.8,
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: const Color(0xFF38BDF8).withOpacity(pressed ? 0.55 : 0.2),
              blurRadius: pressed ? 16 : 8,
            ),
          ],
        ),
        child: Icon(
          Icons.sports_esports_rounded,
          color: pressed ? const Color(0xFF080C14) : const Color(0xFF38BDF8),
          size: 24,
        ),
      ),
    );
  }

  Widget _buildSettingsDrawer(PocketPadControllerClient client) {
    return Drawer(
      backgroundColor: const Color(0xFF0F1624),
      width: 310,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                const Text(
                  'Controller Settings',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const Divider(color: Color(0xFF1E293B)),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                const Text(
                  'Stick Deadzone',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  '${(client.deadzone * 100).round()}%',
                  style: const TextStyle(
                    color: Color(0xFF38BDF8),
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            Slider(
              value: client.deadzone,
              min: 0.0,
              max: 0.35,
              divisions: 35,
              activeColor: const Color(0xFF38BDF8),
              onChanged: (v) => unawaited(client.updateSettings(deadzone: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Rumble & Haptics'),
              subtitle: const Text(
                'Xbox vibration & tactile button feedback',
                style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
              ),
              value: client.hapticsEnabled,
              activeColor: const Color(0xFF38BDF8),
              onChanged: (v) =>
                  unawaited(client.updateSettings(hapticsEnabled: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Analog Trigger Drag (LT/RT)'),
              subtitle: const Text(
                'Vertical drag modulates 0–255 pressure',
                style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
              ),
              value: client.triggerAnalogDrag,
              activeColor: const Color(0xFF38BDF8),
              onChanged: (v) =>
                  unawaited(client.updateSettings(triggerAnalogDrag: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('D-Pad Swipe Mode'),
              subtitle: const Text(
                'Slide thumb smoothly across 8 directions',
                style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
              ),
              value: client.dpadSwipeMode,
              activeColor: const Color(0xFF38BDF8),
              onChanged: (v) =>
                  unawaited(client.updateSettings(dpadSwipeMode: v)),
            ),
            const SizedBox(height: 8),
            const Text(
              'Player Slot',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            SegmentedButton<int>(
              segments: const <ButtonSegment<int>>[
                ButtonSegment<int>(value: 0, label: Text('P1')),
                ButtonSegment<int>(value: 1, label: Text('P2')),
                ButtonSegment<int>(value: 2, label: Text('P3')),
                ButtonSegment<int>(value: 3, label: Text('P4')),
              ],
              selected: <int>{client.playerId},
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) {
                  client.setPlayerId(selection.first);
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDisconnectedOverlay(PocketPadControllerClient client) {
    return Container(
      color: Colors.black.withOpacity(0.76),
      child: Center(
        child: Card(
          color: const Color(0xFF131B2C),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFF334155)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(
                  Icons.wifi_off_rounded,
                  color: Color(0xFFF87171),
                  size: 36,
                ),
                const SizedBox(height: 12),
                Text(
                  client.errorMessage ?? 'Connection lost',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    OutlinedButton(
                      onPressed: _disconnectAndExit,
                      child: const Text('Back to Hosts'),
                    ),
                    const SizedBox(width: 12),
                    if (client.connectedHost != null)
                      FilledButton(
                        onPressed: () =>
                            unawaited(client.connect(client.connectedHost!)),
                        child: const Text('Reconnect'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
