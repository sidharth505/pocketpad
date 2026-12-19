import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef StickChangedCallback = void Function(double x, double y);

/// Multi-touch safe virtual analog stick using raw [Listener] and [PointerEvent.pointer]
/// tracking so it never enters Flutter's GestureArena or steals touches from other controls.
class AnalogStick extends StatefulWidget {
  const AnalogStick({
    super.key,
    required this.label,
    required this.onChanged,
    this.size = 156,
    this.deadzone = 0.08,
    this.accentColor = const Color(0xFF38BDF8),
    this.hapticsEnabled = true,
  });

  final String label;
  final StickChangedCallback onChanged;
  final double size;
  final double deadzone;
  final Color accentColor;
  final bool hapticsEnabled;

  @override
  State<AnalogStick> createState() => _AnalogStickState();
}

class _AnalogStickState extends State<AnalogStick> {
  int? _activePointerId;
  // Visual normalized thumb offset in UI space (+x right, +y down).
  Offset _uiOffset = Offset.zero;
  double _lastSentX = 0.0;
  double _lastSentY = 0.0;

  double get _thumbRadius => widget.size * 0.23;
  double get _maxTravel => (widget.size * 0.5) - _thumbRadius - 6.0;

  void _updateFromLocalPosition(Offset localPos) {
    final center = Offset(widget.size * 0.5, widget.size * 0.5);
    final rawDelta = localPos - center;
    final maxTravel = _maxTravel > 1.0 ? _maxTravel : 1.0;

    // Radial clamp to circular gate.
    final dist = rawDelta.distance;
    final clampedDelta =
        dist > maxTravel ? (rawDelta / dist) * maxTravel : rawDelta;

    final rawNormX = (clampedDelta.dx / maxTravel).clamp(-1.0, 1.0);
    // Negate Y so dragging UP emits +1.0 (matching PROTOCOL.md: +32767 up, -32768 down).
    final rawNormY = (-clampedDelta.dy / maxTravel).clamp(-1.0, 1.0);

    final mag = math.sqrt(rawNormX * rawNormX + rawNormY * rawNormY);
    final dz = widget.deadzone.clamp(0.0, 0.45);

    double outX = 0.0;
    double outY = 0.0;
    if (mag > dz && mag > 0.0) {
      final rescaled = ((mag - dz) / (1.0 - dz)).clamp(0.0, 1.0);
      outX = (rawNormX / mag) * rescaled;
      outY = (rawNormY / mag) * rescaled;
    }

    setState(() {
      _uiOffset = Offset(clampedDelta.dx / maxTravel, clampedDelta.dy / maxTravel);
    });

    if (outX != _lastSentX || outY != _lastSentY) {
      _lastSentX = outX;
      _lastSentY = outY;
      widget.onChanged(outX, outY);
    }
  }

  void _releasePointer(int pointerId) {
    if (_activePointerId != pointerId) return;
    _activePointerId = null;
    setState(() {
      _uiOffset = Offset.zero;
    });
    if (_lastSentX != 0.0 || _lastSentY != 0.0) {
      _lastSentX = 0.0;
      _lastSentY = 0.0;
      widget.onChanged(0.0, 0.0);
    }
  }

  @override
  void dispose() {
    _activePointerId = null;
    if (_lastSentX != 0.0 || _lastSentY != 0.0) {
      _lastSentX = 0.0;
      _lastSentY = 0.0;
      widget.onChanged(0.0, 0.0);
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
          if (_activePointerId != null) return;
          _activePointerId = event.pointer;
          if (widget.hapticsEnabled) {
            HapticFeedback.selectionClick();
          }
          _updateFromLocalPosition(event.localPosition);
        },
        onPointerMove: (event) {
          if (event.pointer != _activePointerId) return;
          _updateFromLocalPosition(event.localPosition);
        },
        onPointerUp: (event) => _releasePointer(event.pointer),
        onPointerCancel: (event) => _releasePointer(event.pointer),
        child: CustomPaint(
          painter: _AnalogStickPainter(
            uiOffset: _uiOffset,
            thumbRadius: _thumbRadius,
            maxTravel: _maxTravel,
            deadzone: widget.deadzone,
            active: _activePointerId != null,
            accentColor: widget.accentColor,
            label: widget.label,
          ),
        ),
      ),
    );
  }
}

class _AnalogStickPainter extends CustomPainter {
  const _AnalogStickPainter({
    required this.uiOffset,
    required this.thumbRadius,
    required this.maxTravel,
    required this.deadzone,
    required this.active,
    required this.accentColor,
    required this.label,
  });

  final Offset uiOffset;
  final double thumbRadius;
  final double maxTravel;
  final double deadzone;
  final bool active;
  final Color accentColor;
  final String label;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final outerRadius = size.width * 0.5 - 2;

    // Outer recessed well
    final wellPaint = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          const Color(0xFF0A0E16),
          const Color(0xFF151C2C),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: outerRadius));
    canvas.drawCircle(center, outerRadius, wellPaint);

    // Outer ring border
    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = active ? 2.2 : 1.5
      ..color = active
          ? accentColor.withOpacity(0.75)
          : const Color(0xFF2B364D);
    canvas.drawCircle(center, outerRadius, borderPaint);

    // Crosshairs
    final guidePaint = Paint()
      ..color = const Color(0xFF232D42)
      ..strokeWidth = 1.0;
    canvas.drawLine(
      Offset(center.dx - outerRadius + 10, center.dy),
      Offset(center.dx + outerRadius - 10, center.dy),
      guidePaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - outerRadius + 10),
      Offset(center.dx, center.dy + outerRadius - 10),
      guidePaint,
    );

    // Deadzone ring indicator
    if (deadzone > 0.01) {
      final dzPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = accentColor.withOpacity(0.18);
      canvas.drawCircle(center, maxTravel * deadzone, dzPaint);
    }

    // Thumbstick cap
    final thumbCenter = center + uiOffset * maxTravel;

    if (active) {
      final glowPaint = Paint()
        ..color = accentColor.withOpacity(0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
      canvas.drawCircle(thumbCenter, thumbRadius + 4, glowPaint);
    }

    final capPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.25, -0.3),
        colors: <Color>[
          active ? const Color(0xFF334155) : const Color(0xFF273247),
          const Color(0xFF141B29),
        ],
      ).createShader(Rect.fromCircle(center: thumbCenter, radius: thumbRadius));
    canvas.drawCircle(thumbCenter, thumbRadius, capPaint);

    final capRimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = active ? 2.0 : 1.4
      ..color = active ? accentColor : const Color(0xFF475569);
    canvas.drawCircle(thumbCenter, thumbRadius, capRimPaint);

    // Inner concave dish ring
    canvas.drawCircle(
      thumbCenter,
      thumbRadius * 0.68,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xFF0F172A),
    );

    // Label ('L' or 'R')
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: active ? accentColor : const Color(0xFF94A3B8),
          fontSize: thumbRadius * 0.52,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      thumbCenter - Offset(tp.width * 0.5, tp.height * 0.5),
    );
  }

  @override
  bool shouldRepaint(covariant _AnalogStickPainter oldDelegate) {
    return oldDelegate.uiOffset != uiOffset ||
        oldDelegate.active != active ||
        oldDelegate.deadzone != deadzone ||
        oldDelegate.accentColor != accentColor;
  }
}
