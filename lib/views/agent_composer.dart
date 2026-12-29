import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/agent/intent.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'dashboard/style.dart';

class AgentComposer extends StatelessWidget {
  const AgentComposer({
    super.key,
    required this.controller,
    required this.profile,
    required this.mode,
    required this.enabled,
    required this.onChanged,
    required this.onPreview,
  });

  final TextEditingController controller;
  final String profile;
  final String mode;
  final bool enabled;
  final VoidCallback onChanged;
  final VoidCallback? onPreview;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final colors = context.colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: DashboardColors.of(context).card,
        shape: AppShape.all(22),
        shadows: DashboardShadows.e1(context),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                GlyphIcon(AppGlyphs.sparkle, size: 24, color: colors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l.agentRoutes,
                    style: AppTextStyle.title3.of(context, emphasized: true),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                GlyphIcon(
                  AppGlyphs.profiles,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    profile,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  mode,
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(color: colors.primary),
                ),
              ],
            ),
            const SizedBox(height: 16),
            CallbackShortcuts(
              bindings: {
                if (enabled && onPreview != null)
                  SingleActivator(
                    LogicalKeyboardKey.enter,
                    control: !system.isMacOS,
                    meta: system.isMacOS,
                    includeRepeats: false,
                  ): () {
                    if (controller.value.composing.isCollapsed) onPreview!();
                  },
              },
              child: TextField(
                controller: controller,
                enabled: enabled,
                keyboardType: TextInputType.multiline,
                minLines: 4,
                maxLines: 10,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                inputFormatters: [LengthLimitingTextInputFormatter(2048)],
                decoration: InputDecoration(
                  hintText: l.agentPrompt,
                  hintMaxLines: 3,
                ),
                onChanged: (_) => onChanged(),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              l.agentRouteHelp,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: colors.onSurfaceVariant),
            ),
            if (onPreview != null) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: onPreview,
                icon: const GlyphIcon(AppGlyphs.sparkle, size: 18, fill: 1),
                label: Text(l.preview),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The sample and an unbound draft show the requested regions, never inferred
/// proxy names. Only the review editor can resolve a route and apply it.
class AgentRouteMap extends StatelessWidget {
  const AgentRouteMap({
    super.key,
    required this.routes,
    required this.title,
    required this.hint,
  });

  final List<RouteIntent> routes;
  final String title;
  final String hint;

  static const _tones = [
    Color(0xff73eed1),
    Color(0xff85c2ff),
    Color(0xffc6aaff),
    Color(0xffffc68e),
  ];

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    const white = Color(0xfff4f8ff);
    final label = AppTextStyle.footnote
        .of(context)
        .copyWith(color: const Color(0xffaabdd8));
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: AppShape.all(22),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff13243e), Color(0xff0e182d), Color(0xff182342)],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              title,
              style: AppTextStyle.title3
                  .of(context, emphasized: true)
                  .copyWith(color: white),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(child: Text(l.agentService, style: label)),
                Expanded(
                  child: Text(
                    l.ruleTarget,
                    style: label,
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            for (final (index, route) in routes.indexed)
              _RouteLine(route: route, color: _tones[index % _tones.length]),
            const SizedBox(height: 14),
            const ColoredBox(
              color: Color(0x30658bb2),
              child: SizedBox(height: 1),
            ),
            const SizedBox(height: 14),
            Text(hint, style: label),
          ],
        ),
      ),
    );
  }
}

class _RouteLine extends StatelessWidget {
  const _RouteLine({required this.route, required this.color});
  final RouteIntent route;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final target = route.destination == 'DIRECT'
        ? context.appLocalizations.direct
        : route.destination;
    final style = AppTextStyle.subheadline.of(context, emphasized: true);
    return Semantics(
      label: '${route.service} → $target',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Expanded(
              flex: 4,
              child: Text(
                route.service,
                style: style.copyWith(color: const Color(0xfff4f8ff)),
              ),
            ),
            Expanded(
              flex: 3,
              child: CustomPaint(
                painter: _RouteLinePainter(color),
                child: const SizedBox(height: 16),
              ),
            ),
            Expanded(
              flex: 4,
              child: Text(
                target,
                style: style.copyWith(color: color),
                textAlign: TextAlign.end,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RouteLinePainter extends CustomPainter {
  const _RouteLinePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 20) return;
    final y = size.height / 2;
    final paint = Paint()
      ..color = color.withValues(alpha: .45)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final start = Offset(6, y);
    final end = Offset(size.width - 6, y);
    canvas.drawLine(start, end, paint);
    paint.color = color;
    canvas.drawCircle(start, 2.5, paint);
    canvas.drawLine(end - const Offset(4, 4), end, paint);
    canvas.drawLine(end - const Offset(4, -4), end, paint);
  }

  @override
  bool shouldRepaint(_RouteLinePainter oldDelegate) =>
      color != oldDelegate.color;
}
