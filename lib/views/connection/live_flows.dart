import 'package:clock/clock.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/connection/flow_canvas.dart';
import 'package:fl_clash/features/connection/flow_demo.dart';
import 'package:fl_clash/features/connection/flow_sample.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dashboard/style.dart';
import 'flow_board.dart';

class LiveFlowEntry extends StatelessWidget {
  const LiveFlowEntry({super.key});

  @override
  Widget build(BuildContext context) => ListItem.open(
    title: Text(context.appLocalizations.flowTitle),
    leading: const GlyphIcon(AppGlyphs.swap),
    widget: const LiveFlowsView(),
  );
}

class LiveFlowsView extends ConsumerStatefulWidget {
  const LiveFlowsView({super.key});

  @override
  ConsumerState<LiveFlowsView> createState() => _LiveFlowsViewState();
}

class _LiveFlowsViewState extends ConsumerState<LiveFlowsView> {
  var _query = '';

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(currentProfileIdProvider);
    final online =
        ref.watch(isStartProvider) &&
        ref.watch(coreStatusProvider) == CoreStatus.connected;
    return Scaffold(
      title: context.appLocalizations.flowTitle,
      searchState: AppBarSearchState(
        onSearch: (q) => setState(() => _query = q.trim().toLowerCase()),
      ),
      body: _LiveBody(
        key: ValueKey((profile, online)),
        query: _query,
        online: online,
      ),
    );
  }
}

class _LiveBody extends ConsumerStatefulWidget {
  const _LiveBody({super.key, required this.query, required this.online});
  final String query;
  final bool online;

  @override
  ConsumerState<_LiveBody> createState() => _LiveBodyState();
}

class _LiveBodyState extends ConsumerState<_LiveBody>
    with
        WidgetsBindingObserver,
        ActivePollingMixin<_LiveBody>,
        RouteMotionHoldMixin<_LiveBody>,
        ConnectionCountersMixin<_LiveBody> {
  final _sampler = FlowSampler();
  final _pathIndex = ListController();
  FlowDemo? _demo;
  late final ScrollController _controller;
  late final ScrollController _listController;
  late final ScrollController _detailController;
  var _snapshot = const FlowSnapshot.empty();
  var _order = <FlowRoute>[];
  var _lanes = <TrafficFlow>[];
  var _rows = <TrafficFlow>[];
  FlowRoute? _selected;
  FlowKind? _filter;
  bool _paused = false;

  @override
  Duration get pollInterval => const Duration(milliseconds: 200);

  @override
  bool pollsDuring(AppLifecycleState? state) =>
      super.pollsDuring(state) ||
      (system.isDesktop && state == AppLifecycleState.inactive);

  @override
  bool get canPoll =>
      super.canPoll && (widget.online || _demo != null) && !_paused;

  @override
  bool get showsConnectionTraffic => widget.online && canPoll;

  @override
  void initState() {
    super.initState();
    _controller = sheetScrollController(context);
    _listController = sheetScrollController(context);
    _detailController = sheetScrollController(context);
  }

  @override
  void dispose() {
    _pathIndex.dispose();
    _detailController.dispose();
    _listController.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_LiveBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query) _selectRows();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final previous = canPoll;
    super.didChangeAppLifecycleState(state);
    if (previous == canPoll) return;
    syncConnectionCounters();
    setState(() {});
  }

  @override
  void didStartPolling() {
    _sampler.reset();
  }

  @override
  Future<void> poll(PollGuard isCurrent) async {
    if (!canPoll) return;
    final demo = _demo;
    final log = demo == null ? ref.read(requestsProvider) : demo.advance();
    final next = _sampler.read(log, clock.now());
    if (next == null) return;
    updateWhenRouteSettled(() {
      if (!isCurrent() || _paused) return;
      setState(() {
        _snapshot = next;
        _selectRows();
      });
    });
  }

  void _selectRows() {
    _rows = [
      for (final flow in _snapshot.flows)
        if ((_filter == null || flow.kind == _filter) &&
            flow.matches(widget.query))
          flow,
    ];
    if (!_rows.any((f) => f.route == _selected)) _selected = null;
    final chosen = FlowSnapshot(_rows, 0, 0, 0).lanes(_order);
    if (_selected != null && !chosen.any((f) => f.route == _selected)) {
      chosen.last = _rows.firstWhere((f) => f.route == _selected);
    }
    _lanes = chosen;
    _order = [for (final f in chosen) f.route];
  }

  void _choose(FlowRoute key) => setState(() {
    _selected = key == _selected ? null : key;
    _selectRows();
  });

  void _fromGraph(FlowRoute route) {
    _choose(route);
    if (!_pathIndex.isAttached || _selected == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_listController.hasClients ||
          !_pathIndex.isAttached ||
          _selected != route ||
          _listController.position.maxScrollExtent <= 0) {
        return;
      }
      final index = _rows.indexWhere((flow) => flow.route == route);
      if (index < 0) return;
      // The list includes the path count above its first route.
      _pathIndex.jumpToItem(
        index: index + 1,
        scrollController: _listController,
        alignment: .4,
      );
    });
  }

  void _reveal(FlowRoute key) {
    _choose(key);
    if (_selected == null || !_controller.hasClients) return;
    final top = _controller.position.minScrollExtent;
    if (_controller.offset <= top) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpTo(top);
    } else {
      _controller.animateTo(
        top,
        duration: const Duration(milliseconds: 270),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _pause() {
    setState(() => _paused = !_paused);
    syncConnectionCounters();
    if (_paused) {
      stopPolling();
    } else {
      restartPolling();
    }
  }

  void _toggleDemo() {
    if (widget.online) return;
    stopPolling();
    setState(() {
      _demo = _demo == null ? FlowDemo() : null;
      _snapshot = const FlowSnapshot.empty();
      _filter = null;
      _paused = false;
      _selected = null;
      _selectRows();
    });
    if (_demo != null) startPolling();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final selected = _rows.where((f) => f.route == _selected).firstOrNull;
    final demo = _demo != null;
    final active = widget.online || demo;
    final top = context.contentTopPadding + 8;
    final bottom = 24 + context.bottomInset;
    final margin = context.listInsets.margin;
    final board = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (demo) _DemoBanner(running: true, onToggle: _toggleDemo),
        if (active) ...[
          _Filters(
            value: _filter,
            paused: _paused,
            pause: _pause,
            select: (k) => setState(() {
              _filter = k;
              _selectRows();
            }),
          ),
          const SizedBox(height: 10),
        ],
        FlowBoard(
          snapshot: _snapshot,
          lanes: _lanes,
          selected: _selected,
          onSelect: _fromGraph,
          paused: _paused || (active && !canPoll),
          active: active,
          demo: demo,
          filtered: _filter != null || widget.query.isNotEmpty,
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, box) {
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        final wide = box.maxWidth >= 840 * scale.clamp(1, 1.5);
        if (!wide) {
          return _routeList(
            context,
            controller: _controller,
            board: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!active) _DemoBanner(running: false, onToggle: _toggleDemo),
                board,
                if (selected != null) _Detail(flow: selected),
              ],
            ),
            padding: context.listInsets.page(top: top, bottom: bottom),
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ListView(
                controller: _controller,
                padding: EdgeInsets.fromLTRB(margin, top, 0, bottom),
                children: [
                  board,
                  if (!demo) ListFooter(text: l.flowScope, last: true),
                ],
              ),
            ),
            SizedBox(
              width: (box.maxWidth * .37).clamp(330.0, 460.0),
              child: Padding(
                padding: context.listInsets.page(top: top),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (selected != null)
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight:
                              (box.maxHeight - top).clamp(0.0, 720.0) * .43,
                        ),
                        child: SingleChildScrollView(
                          controller: _detailController,
                          key: ValueKey(selected.route),
                          child: _Detail(flow: selected, inset: false),
                        ),
                      ),
                    Expanded(
                      child: _routeList(
                        context,
                        controller: _listController,
                        padding: EdgeInsets.only(bottom: bottom),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _routeList(
    BuildContext context, {
    required ScrollController controller,
    required EdgeInsets padding,
    Widget? board,
  }) {
    final l = context.appLocalizations;
    final footer = board != null && _demo == null;
    return PrismListView(
      controller: controller,
      listController: board == null ? _pathIndex : null,
      padding: padding,
      itemCount: 1 + _rows.length + (footer ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ?board,
              Padding(
                padding: EdgeInsets.fromLTRB(6, board != null ? 16 : 8, 6, 12),
                child: Text(
                  '${l.flowRoutes}  ·  ${_rows.length}',
                  style: AppTextStyle.headline.of(context),
                ),
              ),
              if (board == null && _rows.isEmpty)
                _EmptyRoutes(
                  text: !widget.online && _demo == null
                      ? l.flowDemoNotice
                      : _filter != null || widget.query.isNotEmpty
                      ? l.noData
                      : l.flowWaiting,
                  onDemo: !widget.online && _demo == null ? _toggleDemo : null,
                ),
            ],
          );
        }
        if (i == _rows.length + 1) {
          return ListFooter(text: l.flowScope, last: true);
        }
        final f = _rows[i - 1];
        final lane = _lanes.indexWhere((it) => it.route == f.route);
        final selected = _selected == f.route;
        final color = selected ? context.colorScheme.primary : null;
        return Semantics(
          selected: selected,
          child: ItemPositionProvider(
            position: ItemPosition.get(i - 1, _rows.length),
            child: ListItem(
              leading: Container(
                width: selected ? 12 : 8,
                height: selected ? 12 : 8,
                decoration: ShapeDecoration(
                  shape: AppShape.circle,
                  color: lane < 0
                      ? context.colorScheme.outlineVariant
                      : flowColor(f, lane),
                ),
              ),
              horizontalTitleGap: 10,
              title: Text(
                f.route.target.isEmpty ? '—' : f.route.target,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.subheadline
                    .of(context, emphasized: selected)
                    .copyWith(color: color),
              ),
              subtitle: Text(
                [
                  if (f.route.client.isNotEmpty) f.route.client,
                  flowExit(context, f),
                ].join(' → '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Text(
                f.active == 0
                    ? l.flowEnded
                    : '${dashboardTraffic(f.upRate + f.downRate)}/s',
                style: context.listCaptionStyle.toTabular.copyWith(
                  color: color,
                ),
              ),
              onTap: () => _reveal(f.route),
            ),
          ),
        );
      },
    );
  }
}

class _DemoBanner extends StatelessWidget {
  const _DemoBanner({required this.running, required this.onToggle});
  final bool running;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final hint = Text(l.flowDemoNotice, style: DashboardText.label(context));
    final button = running
        ? OutlinedButton(onPressed: onToggle, child: Text(l.flowDemoEnd))
        : FilledButton(onPressed: onToggle, child: Text(l.flowDemoStart));
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth <
              420 * (MediaQuery.textScalerOf(context).scale(16) / 16)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [hint, const SizedBox(height: 8), button],
            );
          }
          return Row(
            children: [
              Expanded(child: hint),
              const SizedBox(width: 10),
              button,
            ],
          );
        },
      ),
    );
  }
}

class _EmptyRoutes extends StatelessWidget {
  const _EmptyRoutes({required this.text, required this.onDemo});
  final String text;
  final VoidCallback? onDemo;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: AppShape.all(18),
        color: DashboardColors.of(context).card,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 56, horizontal: 18),
        child: Column(
          children: [
            GlyphIcon(
              AppGlyphs.radar,
              size: 36,
              color: context.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              text,
              textAlign: TextAlign.center,
              style: DashboardText.cardTitle(context),
            ),
            if (onDemo != null) ...[
              const SizedBox(height: 16),
              FilledButton(
                onPressed: onDemo,
                child: Text(context.appLocalizations.flowDemoStart),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({
    required this.value,
    required this.paused,
    required this.pause,
    required this.select,
  });
  final FlowKind? value;
  final bool paused;
  final VoidCallback pause;
  final ValueChanged<FlowKind?> select;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final labels = <FlowKind?, String>{
      null: l.connectionsAll,
      FlowKind.proxy: l.flowProxy,
      FlowKind.direct: l.direct,
      FlowKind.reject: l.httpAnswerReject,
    };
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Wrap(
          spacing: 2,
          children: [
            for (final MapEntry(:key, :value) in labels.entries)
              Semantics(
                selected: this.value == key,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: this.value == key
                        ? context.colorScheme.primaryContainer
                        : const Color(0x00000000),
                    shape: AppShape.full,
                  ),
                  child: TextButton(
                    onPressed: () => select(key),
                    child: Text(value),
                  ),
                ),
              ),
          ],
        ),
        TextButton(
          onPressed: pause,
          child: Text(paused ? l.flowResume : l.flowPause),
        ),
      ],
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.flow, this.inset = true});
  final TrafficFlow flow;
  final bool inset;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final meta = flow.example.metadata;
    final route = flow.route;
    final chain = route.chain.isEmpty ? l.flowUnknown : route.chain;
    final source = [
      if (meta.sourceIP != route.client) meta.sourceIP,
      ...meta.sourceGeoIP,
    ].where((s) => s.isNotEmpty).join(' ');
    final destination = [
      meta.destinationIP,
      ...meta.destinationGeoIP,
    ].where((s) => s.isNotEmpty).join(' ');
    final subtitle = DashboardText.label(context);
    return Padding(
      padding: inset ? const EdgeInsets.only(top: 12) : EdgeInsets.zero,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: AppShape.all(18),
          color: DashboardColors.of(context).card,
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  route.client,
                  route.target,
                ].where((s) => s.isNotEmpty).join(' → '),
                style: AppTextStyle.headline.of(context),
              ),
              const SizedBox(height: 6),
              Text(
                chain,
                style: AppTextStyle.subheadline
                    .of(context, emphasized: true)
                    .copyWith(color: context.colorScheme.primary),
              ),
              const SizedBox(height: 6),
              Text(
                [
                  if (route.rule.isNotEmpty) route.rule,
                  meta.network.toUpperCase(),
                  [source, destination].where((s) => s.isNotEmpty).join(' → '),
                ].where((s) => s.isNotEmpty).join('  ·  '),
                style: subtitle,
              ),
              const SizedBox(height: 6),
              Text(
                '${l.connectionsActive} ${flow.active} / ${flow.requests}   ↑ ${dashboardTraffic(flow.upload)}   ↓ ${dashboardTraffic(flow.download)}',
                style: subtitle,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
