import 'package:fl_clash/features/connection/flow_sample.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 1, 2, 12);
DateTime _at(int ms) => _now.add(Duration(milliseconds: ms));

TrackerInfo _sample(
  int id, {
  String? host,
  int start = -6000,
  String process = 'Browser.exe',
  List<String> chains = const ['London', 'UK', 'AUTO'],
  int download = 0,
}) => TrackerInfo(
  id: id,
  start: _at(start),
  metadata: Metadata(
    network: 'tcp',
    host: host ?? '$id.example',
    process: process,
    destinationIP: '192.0.2.8',
  ),
  chains: chains,
  rule: 'DOMAIN-SUFFIX',
  rulePayload: 'example',
  download: download,
);

void main() {
  test(
    'groups by client, target, rule and actual exit without guessing a missing exit',
    () {
      final log = ConnectionLog(8).open([
        _sample(1, host: 'a.example', process: r'C:\Program Files\Browser.exe'),
        _sample(2, host: 'a.example'),
        _sample(3, host: 'a.example', chains: const ['Tokyo', 'AUTO']),
        _sample(4, host: 'a.example', chains: const ['DIRECT']),
        _sample(5, host: 'a.example', chains: const ['REJECT-DROP']),
        _sample(6, host: 'a.example', chains: const []),
        _sample(7, host: 'a.example', process: 'Web.exe'),
        _sample(8, host: 'a.example').copyWith(rulePayload: 'other'),
      ]);
      final data = FlowSampler().read(log, _now)!;
      expect(data.total, 8);
      expect(data.flows, hasLength(7));
      final row = data.flows.singleWhere((f) => f.active == 2);
      expect(row.route.client, 'Browser.exe');
      expect(row.route.exit, 'London');
      expect(row.route.chain, 'AUTO → UK → London');
      for (final term in [
        'browser',
        'a.example',
        'london',
        'auto',
        'uk',
        '192.0.2.8',
        'domain-suffix',
      ]) {
        expect(row.matches(term), isTrue, reason: term);
      }
      expect(row.matches('tokyo'), isFalse);
      expect(data.flows.map((f) => f.kind).toSet(), FlowKind.values.toSet());
      expect(data.flows.any((f) => f.moving), isFalse);
    },
  );

  test(
    'one second deltas never charge old totals, survive closure, and settle without events',
    () {
      final sampler = FlowSampler();
      var log = ConnectionLog(8).open([_sample(1, download: 4000000)]);
      expect(sampler.read(log, _now)!.downRate, 0);
      expect(sampler.read(log, _at(100)), isNull);
      log = log.updateTraffic({1: (upload: 200, download: 4000800)});
      final first = sampler.read(log, _at(200))!;
      expect((first.upRate, first.downRate), (200, 800));
      log = log.updateTraffic({1: (upload: 201, download: 4001100)}).close([
        1,
      ], _at(400));
      final closed = sampler.read(log, _at(400))!;
      expect(closed.total, 0);
      expect(closed.flows.single.active, 0);
      expect((closed.upRate, closed.downRate), (201, 1100));
      expect(sampler.read(log, _at(1199)), isNull);
      expect(sampler.read(log, _at(1200))!.downRate, 300);
      expect(sampler.read(log, _at(1400))!.flows.single.moving, isFalse);
      expect(sampler.read(log, _at(4399)), isNull);
      expect(sampler.read(log, _at(4400))!.flows, isEmpty);
    },
  );

  test(
    'a short request entirely between two frames is visible and counted once',
    () {
      final sampler = FlowSampler();
      var log = ConnectionLog(8);
      sampler.read(log, _now);
      log = log.open([_sample(1, start: 40, download: 901)]).close([
        1,
      ], _at(98));
      final snap = sampler.read(log, _at(200))!;
      expect(snap.flows.single.opened, isTrue);
      expect(snap.downRate, 901);
      log = log.open([_sample(2, start: 301)]);
      expect(sampler.read(log, _at(400))!.downRate, 901);
      expect(sampler.read(log, _at(1400))!.downRate, 0);
    },
  );

  test(
    'a counter rollback, clock rollback, long pause or log replacement does not create a spike',
    () {
      final sampler = FlowSampler();
      var log = ConnectionLog(8).open([_sample(1, download: 300)]);
      sampler.read(log, _now);
      log = log.updateTraffic({1: (upload: 0, download: 10)});
      expect(sampler.read(log, _at(200))!.downRate, 0);
      log = log.updateTraffic({1: (upload: 0, download: 40)});
      expect(sampler.read(log, _at(300))!.downRate, 30);
      expect(sampler.read(log, _at(-10))!.downRate, 0);
      log = log.updateTraffic({1: (upload: 0, download: 9000)});
      expect(sampler.read(log, _at(9000))!.downRate, 0);
      log = ConnectionLog(8).open([_sample(1, download: 17000)]);
      expect(sampler.read(log, _at(9200))!.downRate, 0);
      sampler.reset();
      expect(sampler.read(log, _at(9400))!.downRate, 0);
    },
  );

  test(
    'steady lanes do not trade places and an active flow can replace a quiet lane',
    () {
      final sampler = FlowSampler();
      var log = ConnectionLog(
        10,
      ).open([for (var i = 0; i < 6; i++) _sample(i, start: -6000 + i)]);
      final first = sampler.read(log, _now)!.lanes([]);
      final order = first.map((f) => f.route).toList();
      expect(order, hasLength(5));
      log = log.updateTraffic({
        3: (upload: 0, download: 8100),
        2: (upload: 100, download: 0),
      });
      final second = sampler.read(log, _at(200))!.lanes(order);
      expect(second.map((f) => f.route), order);
      log = log.updateTraffic({0: (upload: 0, download: 4800)});
      final third = sampler.read(log, _at(400))!.lanes(order);
      expect(third.first.route, order.first);
      expect(third.last.example.id, 0);
      expect(third, hasLength(5));
    },
  );

  test(
    'a busy new exit can displace steady traffic without reordering the rest',
    () {
      final sampler = FlowSampler();
      var log = ConnectionLog(
        8,
      ).open([for (var i = 0; i < 6; i++) _sample(i, start: -6000 + i)]);
      final first = sampler.read(log, _now)!.lanes([]);
      final order = first.map((f) => f.route).toList();
      log = log.updateTraffic({
        for (var i = 0; i < 6; i++)
          i: (upload: 0, download: i == 0 ? 10400 : 10000 + i),
      });
      expect(
        sampler.read(log, _at(200))!.lanes(order).map((f) => f.route),
        order,
      );
      log = log.updateTraffic({0: (upload: 0, download: 2000000)});
      final chosen = sampler.read(log, _at(400))!.lanes(order);
      expect(chosen.map((f) => f.example.id), [5, 4, 3, 2, 0]);
    },
  );

  test(
    'twenty thousand connections keep the exact total and bounded sampling',
    () {
      final log = ConnectionLog(
        512,
      ).open(Iterable.generate(20000, (i) => _sample(i, start: -30000 + i)));
      final data = FlowSampler().read(log, _now)!;
      expect(data.total, 20000);
      expect(data.flows, hasLength(FlowSampler.limit));
      expect(data.flows.first.example.id, 19999);
      expect(data.lanes([]), hasLength(5));
      expect(log.recentActive(0), isEmpty);
      final closed = log.close([19999, 19998], _now);
      expect(closed.recentActive(3).map((t) => t.id), [19997, 19996, 19995]);
      expect(FlowSampler().read(closed, _now)!.total, 19998);
    },
  );
}
