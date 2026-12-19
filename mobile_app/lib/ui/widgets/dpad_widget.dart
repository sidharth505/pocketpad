import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef DpadChangedCallback = void Function({
  required bool up,
  required bool down,
  required bool left,
  required bool right,
});

/// Multi-touch safe 8-way D-Pad using raw [Listener] and [PointerEvent.pointer] IDs.
class DpadWidget extends StatefulWidget {
  const DpadWidget({
    super.key,
    required this.onChanged,
    this.size = 138,
    this.swipeMode = true,
    this.hapticsEnabled = true,
  });

  final DpadChangedCallback onChanged;
  final double size;
  final bool swipeMode;
  final bool hapticsEnabled;

  @override
  State<DpadWidget> createState() => _DpadWidgetState();
}

class _DpadWidgetState extends State<DpadWidget> {
  final Map<int, ({bool up, bool down, bool left, bool right})> _pointerStates =
      <int, ({bool up, bool down, bool left, bool right})>{};

  bool _up = false;
  bool _down = false;
  bool _left = false;
  bool _right = false;

  ({bool up, bool down, bool left, bool right}) _evaluateDirection(
    Offset localPos,
  ) {
    final center = Offset(widget.size * 0.5, widget.size * 0.5);
    final delta = localPos - center;
    final radius = widget.size * 0.5;
    if (delta.distance < radius * 0.16) {
      return (up: false, down: false, left: false, right: false);
    }

    // Angle in degrees where 0 is right, -90 is up, 90 is down, +/-180 is left.
    final deg = math.atan2(delta.dy, delta.dx) * 180.0 / math.pi;

    // 8-way sectors (45 degrees each; diagonals activate two adjacent cardinals).
    final right = deg >= -67.5 && deg <= 67.5;
    final down = deg >= 22.5 && deg <= 157.5;
    final left = deg >= 112.5 || deg <= -112.5;
    final up = deg <= -22.5 && deg >= -157.5;

    return (up: up, down: down, left: left, right: right);
  }

  void _recomputeAggregate() {
    var nextUp = false;
    var nextDown = false;
    var nextLeft = false;
    var nextRight = false;

    for (final s in _pointerStates.values) {
      nextUp = nextUp || s.up;
      nextDown = nextDown || s.down;
      nextLeft = nextLeft || s.left;
      nextRight = nextRight || s.right;
    }

    // Guard against impossible opposite pairs if two fingers hit opposite sides.
    if (nextUp && nextDown) {
      nextUp = false;
      nextDown = false;
    }
    if (nextLeft && nextRight) {
      nextLeft = false;
      nextRight = false;
    }

    if (nextUp != _up ||
        nextDown != _down ||
        nextLeft != _left ||
        nextRight != _right) {
      if (widget.hapticsEnabled &&
          (nextUp || nextDown || nextLeft || nextRight)) {
        HapticFeedback.selectionClick();
      }
      setState(() {
        _up = nextUp;
        _down = nextDown;
        _left = nextLeft;
        _right = nextRight;
      });
      widget.onChanged(
        up: nextUp,
        down: nextDown,
        left: nextLeft,
        right: nextRight,
      );
    }
  }

  @override
  void dispose() {
    _pointerStates.clear();
    if (_up || _down || _left || _right) {
      widget.onChanged(up: false, down: false, left: false, right: false);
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
          _pointerStates[event.pointer] =
              _evaluateDirection(event.localPosition);
          _recomputeAggregate();
        },
        onPointerMove: (event) {
          if (!widget.swipeMode || !_pointerStates.containsKey(event.pointer)) {
            return;
          }
          _pointerStates[event.pointer] =
              _evaluateDirection(event.localPosition);
          _recomputeAggregate();
        },
        onPointerUp: (event) {
          _pointerStates.remove(event.pointer);
          _recomputeAggregate();
        },
        onPointerCancel: (event) {
          _pointerStates.remove(event.pointer);
          _recomputeAggregate();
        },
        child: CustomPaint(
          painter: _DpadPainter(
            up: _up,
            down: _down,
            left: _left,
            right: _right,
          ),
        ),
      ),
    );
  }
}

class _DpadPainter extends CustomPainter {
  const _DpadPainter({
    required this.up,
    required this.down,
    required this.left,
    required this.right,
  });

  final bool up;
  final bool down;
  final bool left;
  final bool right;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final radius = size.width * 0.5 - 2;

    // Circular dish background
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = const Color(0xFF111827),
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = const Color(0xFF28334A),
    );

    final armLen = radius * 0.86;
    final armHalfWidth = radius * 0.29;
    final c = center;

    // Base cross silhouette
    final crossPath = Path()
      ..moveTo(c.dx - armHalfWidth, c.dy - armLen)
      ..lineTo(c.dx + armHalfWidth, c.dy - armLen)
      ..lineTo(c.dx + armHalfWidth, c.dy - armHalfWidth)
      ..lineTo(c.dx + armLen, c.dy - armHalfWidth)
      ..lineTo(c.dx + armLen, c.dy + armHalfWidth)
      ..lineTo(c.dx + armHalfWidth, c.dy + armHalfWidth)
      ..lineTo(c.dx + armHalfWidth, c.dy + armLen)
      ..lineTo(c.dx - armHalfWidth, c.dy + armLen)
      ..lineTo(c.dx - armHalfWidth, c.dy + armHalfWidth)
      ..lineTo(c.dx - armLen, c.dy + armHalfWidth)
      ..lineTo(c.dx - armLen, c.dy - armHalfWidth)
      ..lineTo(c.dx - armHalfWidth, c.dy - armHalfWidth)
      ..close();

    canvas.drawPath(crossPath, Paint()..color = const Color(0xFF1E293B));
    canvas.drawPath(
      crossPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = const Color(0xFF475569),
    );

    void drawArmHighlight(Rect rect, bool active) {
      if (!active) return;
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(6)),
        Paint()..color = const Color(0xFF38BDF8).withOpacity(0.38),
      );
    }

    drawArmHighlight(
      Rect.fromLTRB(
        c.dx - armHalfWidth + 2,
        c.dy - armLen + 2,
        c.dx + armHalfWidth - 2,
        c.dy - armHalfWidth * 0.4,
      ),
      up,
    );
    drawArmHighlight(
      Rect.fromLTRB(
        c.dx - armHalfWidth + 2,
        c.dy + armHalfWidth * 0.4,
        c.dx + armHalfWidth - 2,
        c.dy + armLen - 2,
      ),
      down,
    );
    drawArmHighlight(
      Rect.fromLTRB(
        c.dx - armLen + 2,
        c.dy - armHalfWidth + 2,
        c.dx - armHalfWidth * 0.4,
        c.dy + armHalfWidth - 2,
      ),
      left,
    );
    drawArmHighlight(
      Rect.fromLTRB(
        c.dx + armHalfWidth * 0.4,
        c.dy - armHalfWidth + 2,
        c.dx + armLen - 2,
        c.dy + armHalfWidth - 2,
      ),
      right,
    );

    // Subtle directional chevrons
    void drawArrow(Offset tip, double angle, bool active) {
      canvas.save();
      canvas.translate(tip.dx, tip.dy);
      canvas.rotate(angle);
      final p = Path()
        ..moveTo(0, -5)
        ..lineTo(5, 3)
        ..lineTo(-5, 3)
        ..close();
      canvas.drawPath(
        p,
        Paint()
          ..color = active ? const Color(0xFF7DD3FC) : const Color(0xFF64748B),
      );
      canvas.restore();
    }

    final arrowDist = armLen * 0.72;
    drawArrow(Offset(c.dx, c.dy - arrowDist), 0, up);
    drawArrow(Offset(c.dx, c.dy + arrowDist), math.pi, down);
    drawArrow(Offset(c.dx - arrowDist, c.dy), -math.pi / 2, left);
    drawArrow(Offset(c.dx + arrowDist, c.dy), math.pi / 2, right);
  }

  @override
  bool shouldRepaint(covariant _DpadPainter oldDelegate) {
    return oldDelegate.up != up ||
        oldDelegate.down != down ||
        oldDelegate.left != left ||
        oldDelegate.right != right;
  }
}
