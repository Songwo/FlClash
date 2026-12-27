import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fl_clash/widgets/active_polling.dart';
import 'package:flutter/widgets.dart';

import 'flow_sample.dart';

const _palette = [
  Color(0xff78c9ff),
  Color(0xffc0a2ff),
  Color(0xffffc176),
  Color(0xff89a4ff),
  Color(0xffff97c9),
];

Color flowColor(TrafficFlow flow, int index) => switch (flow.kind) {
  FlowKind.direct => const Color(0xff48e0bf),
  FlowKind.reject => const Color(0xffff8792),
  FlowKind.unknown => const Color(0xffa0adbf),
  FlowKind.proxy => _palette[index % _palette.length],
};

class FlowGeometry {
  const FlowGeometry(this.size, this.count);

  final Size size;
  final int count;

  double get endpoint =>
      math.min(238, size.width * (size.width < 570 ? .31 : .27));
  Offset get center => size.center(Offset.zero);
  double get radius => (size.width * .052).clamp(13, 30);
  double y(int index) => (index + .5) * size.height / count;

  _Wire _wire(int index) {
    final height = y(index);
    final gap = (center.dx - endpoint) * .60;
    final hub = center + Offset(0, (index - (count - 1) / 2) * radius * .24);
    final a = Offset(endpoint, height);
    final b = Offset(size.width - endpoint, height);
    return _Wire(
      _Leg(a, a.translate(gap, 0), hub.translate(-gap, 0), hub),
      _Leg(hub, hub.translate(gap, 0), b.translate(-gap, 0), b),
    );
  }
}

class _Leg {
  const _Leg(this.a, this.b, this.c, this.d);
  final Offset a;
  final Offset b;
  final Offset c;
  final Offset d;

  Offset point(double t) {
    final u = 1 - t;
    return a * (u * u * u) +
        b * (3 * t * u * u) +
        c * (3 * t * t * u) +
        d * (t * t * t);
  }

  void trace(Path path) => path.cubicTo(b.dx, b.dy, c.dx, c.dy, d.dx, d.dy);
}

class _Wire {
  const _Wire(this.left, this.right);
  final _Leg left;
  final _Leg right;

  Offset point(double t) => t < .5 ? left.point(2 * t) : right.point(2 * t - 1);

  Path path() {
    final path = Path()..moveTo(left.a.dx, left.a.dy);
    left.trace(path);
    right.trace(path);
    return path;
  }
}

class FlowPulse {
  const FlowPulse(this.cycles, this.offset);

  final int cycles;
  final double offset;

  double at(double time) => (cycles * time + offset) % 1;

  FlowPulse retime(int next, double time) =>
      next == cycles ? this : FlowPulse(next, (at(time) - next * time) % 1);
}

typedef _Lane = ({
  Color color,
  bool dim,
  bool up,
  bool down,
  FlowPulse pulse,
  _Wire wire,
});

class FlowCanvas extends StatefulWidget {
  const FlowCanvas({
    super.key,
    required this.geometry,
    required this.flows,
    required this.selected,
    required this.paused,
  });

  final FlowGeometry geometry;
  final List<TrafficFlow> flows;
  final FlowRoute? selected;
  final bool paused;

  @override
  State<FlowCanvas> createState() => _FlowCanvasState();
}

class _FlowCanvasState extends State<FlowCanvas>
    with SingleTickerProviderStateMixin {
  late final _clock = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3600),
  );
  var _enabled = false;
  var _pulses = <FlowRoute, FlowPulse>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled =
        isPageActiveOf(context) && !MediaQuery.disableAnimationsOf(context);
    _sync();
  }

  @override
  void didUpdateWidget(FlowCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  bool _focus(TrafficFlow f) =>
      widget.selected == null || widget.selected == f.route;

  void _sync() {
    _pulses = {
      for (final (index, flow) in widget.flows.indexed)
        flow.route: (_pulses[flow.route] ?? FlowPulse(3, index * .177)).retime(
          switch (flow.upRate + flow.downRate) {
            > 1000000 => 5,
            > 64000 => 4,
            _ => 3,
          },
          _clock.value,
        ),
    };
    final animate =
        _enabled &&
        !widget.paused &&
        widget.flows.any((f) => _focus(f) && f.moving);
    if (animate == _clock.isAnimating) return;
    if (animate) {
      _clock.repeat();
    } else {
      _clock.stop();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lanes = <_Lane>[
      for (final (i, flow) in widget.flows.indexed)
        (
          color: flowColor(flow, i),
          dim: !_focus(flow),
          up: flow.upRate > 0 || flow.opened,
          down: flow.downRate > 0,
          pulse: _pulses[flow.route]!,
          wire: widget.geometry._wire(i),
        ),
    ];
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: CustomPaint(painter: _Wires(widget.geometry, lanes)),
        ),
        if (_clock.isAnimating)
          RepaintBoundary(
            child: CustomPaint(
              painter: _Packets(widget.geometry, lanes, _clock),
            ),
          ),
        RepaintBoundary(child: CustomPaint(painter: _Hub(widget.geometry))),
      ],
    );
  }
}

class _Wires extends CustomPainter {
  const _Wires(this.geometry, this.lanes);
  final FlowGeometry geometry;
  final List<_Lane> lanes;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint();
    final mid = geometry.center;
    ink.shader = ui.Gradient.radial(
      mid,
      math.max(85, size.shortestSide * .61),
      const [Color(0x332469d2), Color(0x002469d2)],
    );
    canvas.drawRect(Offset.zero & size, ink);
    ink
      ..shader = null
      ..color = const Color(0x263f6693);
    for (double dx = 0; dx < mid.dx - geometry.endpoint; dx += 16) {
      for (double y = mid.dy % 16; y < size.height; y += 16) {
        canvas.drawCircle(Offset(mid.dx + dx, y), .8, ink);
        if (dx > 0) canvas.drawCircle(Offset(mid.dx - dx, y), .8, ink);
      }
    }
    for (final lane in lanes) {
      final live = lane.up || lane.down;
      final wire = lane.wire;
      final path = wire.path();
      ink
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      if (live && !lane.dim) {
        ink
          ..strokeWidth = 7
          ..color = lane.color.withValues(alpha: .065);
        canvas.drawPath(path, ink);
      }
      ink
        ..strokeWidth = live ? 1.7 : 1.2
        ..color = lane.color.withValues(
          alpha: lane.dim
              ? .10
              : live
              ? .65
              : .32,
        );
      canvas.drawPath(path, ink);
      ink.style = PaintingStyle.fill;
      for (final pin in [wire.left.a, wire.right.d]) {
        ink.color = lane.color.withValues(alpha: lane.dim ? .03 : .16);
        canvas.drawCircle(pin, 6, ink);
        ink.color = lane.color.withValues(alpha: lane.dim ? .23 : 1);
        canvas.drawCircle(pin, 2.7, ink);
      }
    }
  }

  @override
  bool shouldRepaint(_Wires old) {
    if (old.geometry.size != geometry.size ||
        lanes.length != old.lanes.length) {
      return true;
    }
    for (final (i, l) in lanes.indexed) {
      final before = old.lanes[i];
      if (l.color != before.color ||
          l.dim != before.dim ||
          l.up != before.up ||
          l.down != before.down) {
        return true;
      }
    }
    return false;
  }
}

class _Packets extends CustomPainter {
  _Packets(this.geometry, this.lanes, this.clock) : super(repaint: clock);
  final FlowGeometry geometry;
  final List<_Lane> lanes;
  final Animation<double> clock;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint();
    for (final lane in lanes) {
      if (lane.dim || !(lane.up || lane.down)) continue;
      final phase = lane.pulse.at(clock.value);
      if (lane.up) _beam(canvas, ink, lane, phase, false);
      if (lane.down) _beam(canvas, ink, lane, (phase + .36) % 1, true);
    }
    final t = (clock.value * 4) % 1;
    ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..color = const Color(0xff86caff).withValues(alpha: (1 - t) * .52);
    canvas.drawCircle(geometry.center, geometry.radius * (1.1 + t * .63), ink);
  }

  void _beam(Canvas canvas, Paint ink, _Lane lane, double t, bool back) {
    final offset = Offset(0, back ? 1.65 : -1.65);
    Offset? tail;
    ink.strokeCap = StrokeCap.round;
    for (var n = 12; n >= 0; n--) {
      final position = t - n * .008;
      if (position < 0) continue;
      final point = lane.wire.point(back ? 1 - position : position) + offset;
      final weight = 1 - n / 13;
      ink
        ..strokeWidth = 1 + weight * 2
        ..color = lane.color.withValues(alpha: weight * .92);
      if (tail != null) canvas.drawLine(tail, point, ink);
      tail = point;
      if (n != 0) continue;
      canvas.drawCircle(point, 2.65, ink);
      ink.color = lane.color.withValues(alpha: .24);
      canvas.drawCircle(point, 5.5, ink);
      ink.color = const Color(0xfff1fcff);
      canvas.drawCircle(point, 1.6, ink);
    }
  }

  @override
  bool shouldRepaint(_Packets old) => old.lanes != lanes;
}

class _Hub extends CustomPainter {
  const _Hub(this.geometry);
  final FlowGeometry geometry;

  @override
  void paint(Canvas canvas, Size size) {
    final c = geometry.center;
    final r = geometry.radius;
    final ink = Paint()
      ..shader = ui.Gradient.linear(
        c.translate(-r, -r),
        c.translate(r, r),
        const [Color(0xff345c9a), Color(0xff192945), Color(0xff202c4f)],
        const [0, .58, 1],
      );
    canvas.drawCircle(c, r, ink);
    ink
      ..shader = null
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = const Color(0xff96c7f6);
    canvas.drawCircle(c, r, ink);
    ink
      ..color = const Color(0x4a86baf8)
      ..strokeWidth = 1;
    canvas.drawCircle(c, r * 1.21, ink);
    ink
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = r * .096;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    for (var i = 0; i < 2; i++) {
      ink.color = i == 0 ? const Color(0xff95f6e6) : const Color(0xffe6efff);
      final path = Path()
        ..moveTo(-.49 * r, -.18 * r)
        ..lineTo(.44 * r, -.18 * r)
        ..moveTo(.21 * r, -.42 * r)
        ..lineTo(.46 * r, -.18 * r)
        ..lineTo(.21 * r, .06 * r);
      canvas.drawPath(path, ink);
      canvas.rotate(math.pi);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Hub old) => old.geometry.size != geometry.size;
}
