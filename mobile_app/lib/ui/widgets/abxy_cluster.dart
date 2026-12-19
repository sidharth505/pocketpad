import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef AbxyChangedCallback = void Function({
  required bool a,
  required bool b,
  required bool x,
  required bool y,
});

/// Multi-touch safe Xbox ABXY diamond cluster using raw [Listener] and [PointerEvent.pointer]
/// tracking. Supports simultaneous multi-finger presses and thumb rolling across adjacent buttons.
class AbxyCluster extends StatefulWidget {
  const AbxyCluster({
    super.key,
    required this.onChanged,
    this.size = 160,
    this.hapticsEnabled = true,
  });

  final AbxyChangedCallback onChanged;
  final double size;
  final bool hapticsEnabled;

  @override
  State<AbxyCluster> createState() => _AbxyClusterState();
}

class _AbxyClusterState extends State<AbxyCluster> {
  final Map<int, Offset> _activePointers = <int, Offset>{};

  bool _a = false;
  bool _b = false;
  bool _x = false;
  bool _y = false;

  double get _buttonRadius => widget.size * 0.185;
  double get _spread => widget.size * 0.305;

  Offset get _center => Offset(widget.size * 0.5, widget.size * 0.5);
  Offset get _yPos => _center + Offset(0, -_spread);
  Offset get _aPos => _center + Offset(0, _spread);
  Offset get _xPos => _center + Offset(-_spread, 0);
  Offset get _bPos => _center + Offset(_spread, 0);

  void _recomputePressed() {
    var nextA = false;
    var nextB = false;
    var nextX = false;
    var nextY = false;

    final hitRadius = _buttonRadius * 1.32;

    for (final pos in _activePointers.values) {
      if ((pos - _aPos).distance <= hitRadius) nextA = true;
      if ((pos - _bPos).distance <= hitRadius) nextB = true;
      if ((pos - _xPos).distance <= hitRadius) nextX = true;
      if ((pos - _yPos).distance <= hitRadius) nextY = true;
    }

    if (nextA != _a || nextB != _b || nextX != _x || nextY != _y) {
      final newlyPressed = (nextA && !_a) ||
          (nextB && !_b) ||
          (nextX && !_x) ||
          (nextY && !_y);
      if (newlyPressed && widget.hapticsEnabled) {
        HapticFeedback.lightImpact();
      }
      setState(() {
        _a = nextA;
        _b = nextB;
        _x = nextX;
        _y = nextY;
      });
      widget.onChanged(a: nextA, b: nextB, x: nextX, y: nextY);
    }
  }

  @override
  void dispose() {
    _activePointers.clear();
    if (_a || _b || _x || _y) {
      widget.onChanged(a: false, b: false, x: false, y: false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          _activePointers[event.pointer] = event.localPosition;
          _recomputePressed();
        },
        onPointerMove: (event) {
          if (!_activePointers.containsKey(event.pointer)) return;
          _activePointers[event.pointer] = event.localPosition;
          _recomputePressed();
        },
        onPointerUp: (event) {
          _activePointers.remove(event.pointer);
          _recomputePressed();
        },
        onPointerCancel: (event) {
          _activePointers.remove(event.pointer);
          _recomputePressed();
        },
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            _buildFaceButton(
              center: _yPos,
              label: 'Y',
              color: const Color(0xFFEAB308),
              pressed: _y,
            ),
            _buildFaceButton(
              center: _xPos,
              label: 'X',
              color: const Color(0xFF3B82F6),
              pressed: _x,
            ),
            _buildFaceButton(
              center: _bPos,
              label: 'B',
              color: const Color(0xFFEF4444),
              pressed: _b,
            ),
            _buildFaceButton(
              center: _aPos,
              label: 'A',
              color: const Color(0xFF22C55E),
              pressed: _a,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFaceButton({
    required Offset center,
    required String label,
    required Color color,
    required bool pressed,
  }) {
    final diameter = _buttonRadius * 2;
    return Positioned(
      left: center.dx - _buttonRadius,
      top: center.dy - _buttonRadius,
      width: diameter,
      height: diameter,
      child: IgnorePointer(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 45),
          transform: Matrix4.identity()..scale(pressed ? 0.92 : 1.0),
          transformAlignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(
              center: const Alignment(-0.25, -0.3),
              colors: pressed
                  ? <Color>[color, color.withOpacity(0.75)]
                  : const <Color>[Color(0xFF273247), Color(0xFF131A28)],
            ),
            border: Border.all(
              color: pressed ? Colors.white.withOpacity(0.85) : color.withOpacity(0.75),
              width: pressed ? 2.2 : 1.8,
            ),
            boxShadow: <BoxShadow>[
              if (pressed)
                BoxShadow(
                  color: color.withOpacity(0.55),
                  blurRadius: 16,
                  spreadRadius: 1,
                )
              else
                BoxShadow(
                  color: Colors.black.withOpacity(0.45),
                  blurRadius: 6,
                  offset: const Offset(0, 3),
                ),
            ],
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: pressed ? const Color(0xFF090D16) : color,
              fontSize: _buttonRadius * 0.85,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.4,
            ),
          ),
        ),
      ),
    );
  }
}
