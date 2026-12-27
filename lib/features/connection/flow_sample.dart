import 'dart:collection';
import 'dart:math' as math;

import 'package:fl_clash/models/models.dart';

enum FlowKind { proxy, direct, reject, unknown }

typedef FlowRoute = ({
  String client,
  String target,
  String exit,
  String chain,
  String rule,
});

FlowRoute _routeOf(TrackerInfo info) {
  final meta = info.metadata;
  final path = meta.process.isNotEmpty ? meta.process : meta.processPath;
  final process = path.substring(
    math.max(path.lastIndexOf('/'), path.lastIndexOf('\\')) + 1,
  );
  return (
    client: process.isNotEmpty ? process : meta.sourceIP,
    target: info.title.isNotEmpty ? info.title : meta.remoteDestination,
    exit: info.chains.firstOrNull ?? '',
    chain: info.chains.reversed.join(' → '),
    rule: info.ruleText,
  );
}

class TrafficFlow {
  TrafficFlow(this.route, this.example);

  final FlowRoute route;
  final TrackerInfo example;
  int active = 0;
  int requests = 0;
  int upload = 0;
  int download = 0;
  int upRate = 0;
  int downRate = 0;
  bool opened = false;

  FlowKind get kind => switch (route.exit.toUpperCase()) {
    'DIRECT' => FlowKind.direct,
    'REJECT' || 'REJECT-DROP' => FlowKind.reject,
    '' => FlowKind.unknown,
    _ => FlowKind.proxy,
  };

  bool get moving => opened || upRate > 0 || downRate > 0;
  bool matches(String query) =>
      query.isEmpty ||
      [
        route.client,
        route.target,
        route.chain,
        route.rule,
        example.metadata.sourceIP,
        ...example.metadata.sourceGeoIP,
        example.metadata.destinationIP,
        ...example.metadata.destinationGeoIP,
      ].any((s) => s.toLowerCase().contains(query));
}

class FlowSnapshot {
  const FlowSnapshot(this.flows, this.total, this.upRate, this.downRate);
  const FlowSnapshot.empty() : this(const [], 0, 0, 0);

  final List<TrafficFlow> flows;
  final int total;
  final int upRate;
  final int downRate;

  // Keep retained lanes in place when the counters change their ranking.
  List<TrafficFlow> lanes(List<FlowRoute> previous, {int limit = 5}) {
    final order = {for (final (i, key) in previous.indexed) key: i};
    final best = [...flows]
      ..sort((a, b) {
        if (a.moving != b.moving) return a.moving ? -1 : 1;
        if (a.active == 0 && b.active != 0) return 1;
        if (a.active != 0 && b.active == 0) return -1;
        final byRate = _priority(b, order).compareTo(_priority(a, order));
        return byRate != 0
            ? byRate
            : b.example.start.compareTo(a.example.start);
      });
    final chosen = best.take(limit).toList();
    final priority = {
      for (final (i, f) in chosen.indexed)
        f.route: order[f.route] ?? previous.length + i,
    };
    return chosen
      ..sort((a, b) => priority[a.route]!.compareTo(priority[b.route]!));
  }

  static int _priority(TrafficFlow flow, Map<FlowRoute, int> order) {
    final bytes = flow.upRate + flow.downRate;
    return order.containsKey(flow.route) ? bytes + (bytes >> 2) + 1024 : bytes;
  }
}

typedef _Step = ({int up, int down, bool opened});
typedef _Tick = ({DateTime at, Map<FlowRoute, _Step> routes});

class FlowSampler {
  static const limit = 256;
  static const _recent = Duration(seconds: 4);
  static const _window = Duration(seconds: 1);

  final _ticks = Queue<_Tick>();
  Map<int, TrackerInfo> _previous = {};
  Object? _lineage;
  int _revision = -1;
  DateTime? _expiry;
  DateTime? _last;

  void reset() {
    _ticks.clear();
    _previous = {};
    _lineage = null;
    _revision = -1;
    _expiry = null;
    _last = null;
  }

  FlowSnapshot? read(ConnectionLog log, DateTime now) {
    final last = _last;
    if (!identical(_lineage, log.lineage) ||
        last != null &&
            (now.isBefore(last) || now.difference(last) > _recent)) {
      reset();
    }
    _last = now;
    final cutoff = now.subtract(_window);
    final expired = _ticks.isNotEmpty && !_ticks.first.at.isAfter(cutoff);
    if (log.revision == _revision &&
        !expired &&
        (_expiry == null || _expiry!.isAfter(now))) {
      return null;
    }
    while (_ticks.isNotEmpty && !_ticks.first.at.isAfter(cutoff)) {
      _ticks.removeFirst();
    }

    final visible = log.recentActive(limit);
    _expiry = null;
    for (final item in log.recentReversed(64)) {
      final closed = item.closedAt;
      if (closed == null) continue;
      final until = closed.add(_recent);
      if (!until.isAfter(now)) continue;
      if (_expiry == null || until.isBefore(_expiry!)) _expiry = until;
      visible.add(item);
    }
    final next = <int, TrackerInfo>{};
    final grouped = <FlowRoute, TrafficFlow>{};
    final changes = <FlowRoute, _Step>{};
    for (final info in visible) {
      final key = _routeOf(info);
      final row = grouped.putIfAbsent(key, () => TrafficFlow(key, info));
      row.requests++;
      if (info.isActive) row.active++;
      row.upload += info.upload;
      row.download += info.download;
      final prior = _previous[info.id];
      next[info.id] = info;
      final fresh = prior == null || prior.start != info.start;
      final opened =
          fresh && info.start.isAfter(cutoff) && !info.start.isAfter(now);
      if (fresh && !opened) continue;
      final up = info.upload - (fresh ? 0 : prior.upload);
      final down = info.download - (fresh ? 0 : prior.download);
      if (!opened && up <= 0 && down <= 0) continue;
      final step = changes[key];
      changes[key] = (
        up: (step?.up ?? 0) + (up > 0 ? up : 0),
        down: (step?.down ?? 0) + (down > 0 ? down : 0),
        opened: opened || (step?.opened ?? false),
      );
    }
    if (changes.isNotEmpty) _ticks.add((at: now, routes: changes));
    var upload = 0;
    var download = 0;
    for (final tick in _ticks) {
      for (final MapEntry(:key, :value) in tick.routes.entries) {
        final row = grouped[key];
        if (row == null) continue;
        row.upRate += value.up;
        row.downRate += value.down;
        row.opened |= value.opened;
        upload += value.up;
        download += value.down;
      }
    }
    _previous = next;
    _lineage = log.lineage;
    _revision = log.revision;
    return FlowSnapshot(
      grouped.values.toList(),
      log.activeCount,
      upload,
      download,
    );
  }
}
