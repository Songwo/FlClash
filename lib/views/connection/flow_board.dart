import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/connection/flow_canvas.dart';
import 'package:fl_clash/features/connection/flow_sample.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';

import '../dashboard/style.dart';

const _white = Color(0xfff4f8ff);
const _muted = Color(0xffaabdd8);
const _aqua = Color(0xff73eed1);

String flowExit(BuildContext context, TrafficFlow flow) {
  final l = context.appLocalizations;
  return switch (flow.kind) {
    FlowKind.direct => l.direct,
    FlowKind.reject => flow.route.exit,
    FlowKind.unknown => l.flowUnknown,
    FlowKind.proxy => flow.route.exit,
  };
}

class FlowBoard extends StatelessWidget {
  const FlowBoard({
    super.key,
    required this.snapshot,
    required this.lanes,
    required this.selected,
    required this.onSelect,
    required this.paused,
    required this.active,
    required this.filtered,
    this.demo = false,
  });

  final FlowSnapshot snapshot;
  final List<TrafficFlow> lanes;
  final FlowRoute? selected;
  final ValueChanged<FlowRoute> onSelect;
  final bool paused;
  final bool active;
  final bool filtered;
  final bool demo;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: AppShape.all(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff13243e), Color(0xff0e182d), Color(0xff182342)],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final narrow = box.maxWidth < 550;
          final inset = narrow ? 12.0 : 22.0;
          final label = DashboardText.label(context, color: _muted);
          final small = AppTextStyle.footnote
              .of(context, emphasized: true)
              .copyWith(color: _white);
          return Padding(
            padding: EdgeInsets.symmetric(
              horizontal: inset,
              vertical: narrow ? 16 : 22,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _metrics(context),
                const SizedBox(height: 18),
                const ColoredBox(
                  color: Color(0x245899c7),
                  child: SizedBox(height: 1, width: double.infinity),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(l.flowTarget, style: label, maxLines: 2),
                    ),
                    Text('FlClash', style: small),
                    Expanded(
                      child: Text(
                        l.flowExit,
                        style: label,
                        textAlign: TextAlign.end,
                        maxLines: 2,
                      ),
                    ),
                  ],
                ),
                if (lanes.isEmpty)
                  SizedBox(
                    height: 166,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const GlyphIcon(
                          AppGlyphs.swap,
                          color: _muted,
                          size: 34,
                        ),
                        const SizedBox(height: 10),
                        Flexible(
                          child: Text(
                            filtered ? l.noData : l.flowWaiting,
                            textAlign: TextAlign.center,
                            style: small,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  _Graph(
                    lanes: lanes,
                    selected: selected,
                    onSelect: onSelect,
                    paused: paused,
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: ShapeDecoration(
                        shape: AppShape.circle,
                        color: paused || !active ? _muted : _aqua,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        paused
                            ? l.flowPaused
                            : !active
                            ? l.notRunning
                            : demo
                            ? l.flowDemo
                            : l.flowLive,
                        style: label,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        lanes.isEmpty ? '' : l.flowHint,
                        textAlign: TextAlign.end,
                        style: label,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _metrics(BuildContext context) {
    final l = context.appLocalizations;
    return Row(
      children: [
        Expanded(
          child: _Stat(
            label: l.connections,
            value: dashboardCount(snapshot.total),
            color: _white,
          ),
        ),
        Expanded(
          child: _Stat(
            label: '↑  ${l.upload}',
            value: '${dashboardTraffic(snapshot.upRate)}/s',
            color: const Color(0xff88caff),
          ),
        ),
        Expanded(
          child: _Stat(
            label: '↓  ${l.download}',
            value: '${dashboardTraffic(snapshot.downRate)}/s',
            color: _aqua,
          ),
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, required this.color});
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final role = DashboardText.figure(
      context,
      AppTextStyle.title2,
      color: color,
    );
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DashboardText.label(context, color: _muted),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: role),
          ),
        ],
      ),
    );
  }
}

class _Graph extends StatelessWidget {
  const _Graph({
    required this.lanes,
    required this.selected,
    required this.onSelect,
    required this.paused,
  });
  final List<TrafficFlow> lanes;
  final FlowRoute? selected;
  final ValueChanged<FlowRoute> onSelect;
  final bool paused;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(15) / 15;
      final h = math.max(62.0, 45 * scale + 13);
      final geometry = FlowGeometry(
        Size(box.maxWidth, math.max(145.0, h * lanes.length)),
        lanes.length,
      );
      return SizedBox.fromSize(
        size: geometry.size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: FlowCanvas(
                geometry: geometry,
                flows: lanes,
                selected: selected,
                paused: paused,
              ),
            ),
            for (final (i, flow) in lanes.indexed)
              Positioned(
                left: 0,
                right: 0,
                top: geometry.y(i) - h / 2,
                height: h,
                child: _Pair(
                  flow: flow,
                  width: math.max(1, geometry.endpoint - 9),
                  selected: selected == flow.route,
                  dim: selected != null && selected != flow.route,
                  color: flowColor(flow, i),
                  onTap: () => onSelect(flow.route),
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _Pair extends StatelessWidget {
  const _Pair({
    required this.flow,
    required this.color,
    required this.onTap,
    required this.selected,
    required this.dim,
    required this.width,
  });
  final TrafficFlow flow;
  final double width;
  final Color color;
  final VoidCallback onTap;
  final bool selected;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final target = flow.route.target.isEmpty ? '—' : flow.route.target;
    final exit = flowExit(context, flow);
    final client = flow.route.client.isEmpty
        ? flow.example.metadata.network.toUpperCase()
        : flow.route.client;
    final traffic = flow.upRate + flow.downRate;
    final activity = traffic > 0
        ? '${dashboardTraffic(traffic)}/s'
        : flow.active > 0
        ? '${flow.active} ${l.connectionsActive}'
        : l.flowEnded;
    return Semantics(
      button: true,
      selected: selected,
      label: '$client · $target → $exit · $activity',
      excludeSemantics: true,
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _end(context, target, client, right: false),
              _end(context, exit, activity, right: true),
            ],
          ),
        ),
      ),
    );
  }

  Widget _end(
    BuildContext context,
    String title,
    String caption, {
    required bool right,
  }) {
    final text = width < 126 ? AppTextStyle.footnote : AppTextStyle.subheadline;
    final foreground = dim
        ? _muted.withValues(alpha: .68)
        : right
        ? color
        : _white;
    return SizedBox(
      width: width,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: selected
              ? color.withValues(alpha: .14)
              : const Color(0x00000000),
          shape: AppShape.all(10),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: width > 125 ? 7 : 1,
            vertical: 5,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: right
                ? CrossAxisAlignment.end
                : CrossAxisAlignment.start,
            children: [
              Text(
                !right && width < 126 && title.startsWith('www.')
                    ? title.substring(4)
                    : title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text
                    .of(context, emphasized: true)
                    .copyWith(color: foreground),
              ),
              const SizedBox(height: 3),
              Text(
                caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashboardText.label(
                  context,
                  color: dim ? _muted.withValues(alpha: .55) : _muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
