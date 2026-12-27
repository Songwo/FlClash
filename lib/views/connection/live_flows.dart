import 'package:clock/clock.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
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
    leading: const GlyphIcon(AppGlyphs.radar),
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
  late final _controller = sheetScrollController(context);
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
  bool get canPoll => super.canPoll && widget.online && !_paused;

  @override
  bool get showsConnectionTraffic => canPoll;

  @override
  void dispose() {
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
    if (!showsConnectionTraffic) return;
    final next = _sampler.read(ref.read(requestsProvider), clock.now());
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

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final selected = _rows.where((f) => f.route == _selected).firstOrNull;
    return PrismListView(
      controller: _controller,
      padding: context.listInsets.page().copyWith(
        top: context.contentTopPadding + 8,
        bottom: 24 + context.bottomInset,
      ),
      itemCount: _rows.length + 2,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
              FlowBoard(
                snapshot: _snapshot,
                lanes: _lanes,
                selected: _selected,
                onSelect: _choose,
                paused: _paused || (widget.online && !canPoll),
                active: widget.online,
                filtered: _filter != null || widget.query.isNotEmpty,
              ),
              if (selected != null) _Detail(flow: selected),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 16, 6, 12),
                child: Text(
                  '${l.flowRoutes}  ·  ${_rows.length}',
                  style: AppTextStyle.headline.of(context),
                ),
              ),
            ],
          );
        }
        if (i == _rows.length + 1) {
          return ListFooter(text: l.flowScope, last: true);
        }
        final f = _rows[i - 1];
        return ItemPositionProvider(
          position: ItemPosition.get(i - 1, _rows.length),
          child: ListItem(
            title: Text(
              f.route.target.isEmpty ? '—' : f.route.target,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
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
              style: context.listCaptionStyle.toTabular,
            ),
            onTap: () => _reveal(f.route),
          ),
        );
      },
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
  const _Detail({required this.flow});
  final TrafficFlow flow;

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
      padding: const EdgeInsets.only(top: 12),
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: AppShape.all(18),
          color: context.colorScheme.surfaceContainerLow,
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
