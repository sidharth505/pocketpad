import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Multi-touch safe digital bumper button (`LB` / `RB`) using raw [Listener]
/// and [PointerEvent.pointer] tracking.
class BumperButton extends StatefulWidget {
  const BumperButton({
    super.key,
    required this.label,
    required this.onChanged,
    this.width = 88,
    this.height = 42,
    this.hapticsEnabled = true,
    this.accentColor = const Color(0xFF38BDF8),
  });

  final String label;
  final ValueChanged<bool> onChanged;
  final double width;
  final double height;
  final bool hapticsEnabled;
  final Color accentColor;

  @override
  State<BumperButton> createState() => _BumperButtonState();
}

class _BumperButtonState extends State<BumperButton> {
  final Set<int> _activePointers = <int>{};

  void _update() {
    final next = _activePointers.isNotEmpty;
    setState(() {});
    widget.onChanged(next);
  }

  @override
  void dispose() {
    if (_activePointers.isNotEmpty) {
      _activePointers.clear();
      widget.onChanged(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pressed = _activePointers.isNotEmpty;
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          final wasPressed = _activePointers.isNotEmpty;
          _activePointers.add(event.pointer);
          if (!wasPressed) {
            if (widget.hapticsEnabled) {
              HapticFeedback.selectionClick();
            }
            _update();
          }
        },
        onPointerUp: (event) {
          if (_activePointers.remove(event.pointer) && _activePointers.isEmpty) {
            _update();
          }
        },
        onPointerCancel: (event) {
          if (_activePointers.remove(event.pointer) && _activePointers.isEmpty) {
            _update();
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 45),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            color: pressed
                ? widget.accentColor.withOpacity(0.28)
                : const Color(0xFF172033),
            border: Border.all(
              color: pressed ? widget.accentColor : const Color(0xFF334155),
              width: pressed ? 2.0 : 1.4,
            ),
            boxShadow: pressed
                ? <BoxShadow>[
                    BoxShadow(
                      color: widget.accentColor.withOpacity(0.35),
                      blurRadius: 12,
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            widget.label,
            style: TextStyle(
              color: pressed ? Colors.white : const Color(0xFFCBD5E1),
              fontSize: 13,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
            ),
          ),
        ),
      ),
    );
  }
}

/// Multi-touch safe analog/digital trigger (`LT` / `RT`) using raw [Listener].
/// When [analogDragEnabled] is true, vertical touch/drag position smoothly modulates
/// the trigger from `0.25..1.0` on press and `0.0..1.0` (`0..255`) as the finger slides
/// vertically, while quick taps immediately register strongly.
class TriggerButton extends StatefulWidget {
  const TriggerButton({
    super.key,
    required this.label,
    required this.onChanged,
    this.width = 96,
    this.height = 54,
    this.analogDragEnabled = true,
    this.hapticsEnabled = true,
    this.accentColor = const Color(0xFF818CF8),
  });

  final String label;
  final ValueChanged<double> onChanged;
  final double width;
  final double height;
  final bool analogDragEnabled;
  final bool hapticsEnabled;
  final Color accentColor;

  @override
  State<TriggerButton> createState() => _TriggerButtonState();
}

class _TriggerButtonState extends State<TriggerButton> {
  int? _activePointerId;
  double _value = 0.0;
  double _downY = 0.0;

  void _onDown(PointerDownEvent event) {
    if (_activePointerId != null) return;
    _activePointerId = event.pointer;
    _downY = event.localPosition.dy;

    if (widget.hapticsEnabled) {
      HapticFeedback.lightImpact();
    }

    double next;
    if (!widget.analogDragEnabled) {
      next = 1.0;
    } else {
      // Map vertical position inside trigger pad (top = 0.35, bottom = 1.0)
      // so quick taps anywhere engage cleanly, while vertical drag modulates 0..1.
      final ratio = (event.localPosition.dy / widget.height).clamp(0.0, 1.0);
      next = (0.35 + ratio * 0.65).clamp(0.0, 1.0);
    }

    _setValue(next);
  }

  void _onMove(PointerMoveEvent event) {
    if (event.pointer != _activePointerId) return;
    if (!widget.analogDragEnabled) return;

    // Allow full 0.0..1.0 sweep by sliding up/down relative to widget height or drag delta.
    final dragDelta = (event.localPosition.dy - _downY) / (widget.height * 0.9);
    final baseRatio = (_downY / widget.height).clamp(0.0, 1.0);
    final baseVal = 0.35 + baseRatio * 0.65;
    final next = (baseVal + dragDelta).clamp(0.0, 1.0);
    _setValue(next);
  }

  void _onRelease(int pointerId) {
    if (_activePointerId != pointerId) return;
    _activePointerId = null;
    _setValue(0.0);
  }

  void _setValue(double next) {
    if (next == _value) return;
    if ((next - _value).abs() < 0.004 && next != 0.0 && next != 1.0) return;
    setState(() {
      _value = next;
    });
    widget.onChanged(next);
  }

  @override
  void dispose() {
    _activePointerId = null;
    if (_value != 0.0) {
      _value = 0.0;
      widget.onChanged(0.0);
    }
    super.dispose();
  }

  @override
  void dispose() {
    if (_activePointers.isNotEmpty) {
      _activePointers.clear();
      widget.onChanged(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = _activePointerId != null;
    final pct = (_value * 100).round();

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _onDown,
        onPointerMove: _onMove,
        onPointerUp: (e) => _onRelease(e.pointer),
        onPointerCancel: (e) => _onRelease(e.pointer),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF131B2C),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: active ? widget.accentColor : const Color(0xFF334155),
                width: active ? 2.0 : 1.4,
              ),
            ),
            child: Stack(
              children: <Widget>[
                // Analog fill bar from bottom up
                Align(
                  alignment: Alignment.bottomCenter,
                  child: FractionallySizedBox(
                    widthFactor: 1.0,
                    heightFactor: _value.clamp(0.0, 1.0),
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[
                            widget.accentColor.withOpacity(0.55),
                            widget.accentColor.withOpacity(0.25),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        widget.label,
                        style: TextStyle(
                          color: active ? Colors.white : const Color(0xFFE2E8F0),
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                        ),
                      ),
                      if (widget.analogDragEnabled)
                        Text(
                          active ? '$pct%' : 'ANALOG',
                          style: TextStyle(
                            color: active
                                ? Colors.white.withOpacity(0.85)
                                : const Color(0xFF64748B),
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
