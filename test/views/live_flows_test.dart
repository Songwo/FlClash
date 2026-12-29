import 'dart:io';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/connection/flow_canvas.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/connection/flow_board.dart';
import 'package:fl_clash/views/connection/live_flows.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/added_rules_page.dart';
import '../helpers/test_app.dart';

TrackerInfo _wire(int id, String host, List<String> chain) => TrackerInfo(
  id: id,
  start: DateTime.utc(2019, 1, 1, 0, 0, id),
  metadata: Metadata(
    host: host,
    network: 'tcp',
    process: 'Browser.exe',
    destinationIP: '192.0.2.$id',
  ),
  chains: chain,
  rule: 'MATCH',
  rulePayload: '',
);

Future<ProviderContainer> _show(
  WidgetTester tester, {
  bool online = true,
  double width = 960,
  double textScale = 1,
  bool reduced = false,
}) async {
  final c = containerFor(
    tester,
    size: Size(width, 1080),
    overrides: [
      currentProfileIdProvider.overrideWithBuild((_, _) => 1),
      isStartProvider.overrideWithValue(online),
    ],
  );
  c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
  c.read(requestsProvider.notifier).addRequests([
    _wire(1, 'video.example', ['London', 'UK', 'AUTO']),
    _wire(2, 'local.example', ['DIRECT']),
    _wire(3, 'ad.example', ['REJECT']),
    _wire(4, 'a-very-long-service-hostname.example', [
      'Tokyo via an especially long exit name',
    ]),
  ]);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: TestApp(
        locale: const Locale('zh'),
        homeBuilder: (child) => Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              disableAnimations: reduced,
            ),
            child: child,
          ),
        ),
        child: const LiveFlowsView(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 220));
  return c;
}

FlowBoard _board(WidgetTester tester) =>
    tester.widget<FlowBoard>(find.byType(FlowBoard));

void main() {
  test(
    'pulses stay in place through rate changes and wrap at the clock boundary',
    () {
      var pulse = const FlowPulse(3, .27);
      for (final speed in [5, 4, 3, 5]) {
        final before = pulse.at(.648);
        pulse = pulse.retime(speed, .648);
        expect(pulse.at(.648), closeTo(before, 1e-10));
        expect(pulse.at(1), closeTo(pulse.at(0), 1e-10));
        expect(pulse.at(.649), closeTo((before + speed * .001) % 1, 1e-10));
      }
    },
  );

  testWidgets(
    'an offline page conceals the previous session and acquires no counters',
    (tester) async {
      final c = await _show(tester, online: false);
      expect(_board(tester).active, isFalse);
      expect(_board(tester).lanes, isEmpty);
      expect(find.text('London'), findsNothing);
      expect(c.read(connectionBookProvider).demand.wanted, isFalse);
    },
  );

  testWidgets('offline demo updates, pauses and exits without real counters', (
    tester,
  ) async {
    final c = await _show(tester, online: false, width: 1100);
    final demand = c.read(connectionBookProvider).demand;
    final real = c.read(requestsProvider);
    expect(find.text('演示数据'), findsNothing);
    await tester.tap(find.text('演示流量'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 230));
    expect(_board(tester).demo, isTrue);
    expect(find.text('演示数据'), findsOneWidget);
    expect(find.text('实时更新'), findsNothing);
    expect(_board(tester).lanes, hasLength(5));
    expect(_board(tester).snapshot.downRate, greaterThan(0));
    expect(demand.wanted, isFalse);
    final row = find.text('tiktok.com').last;
    expect(
      tester.getTopLeft(row).dx,
      greaterThan(tester.getTopRight(find.byType(FlowBoard)).dx),
    );
    await tester.tap(row);
    await tester.pump();
    expect(_board(tester).selected?.target, 'tiktok.com');
    expect(find.text('UK → London 01'), findsOneWidget);
    await tester.tap(find.text('暂停画面'));
    await tester.pumpAndSettle();
    final snapshot = _board(tester).snapshot;
    await tester.pump(const Duration(seconds: 2));
    expect(_board(tester).snapshot, same(snapshot));
    await tester.tap(find.text('退出演示'));
    await tester.pumpAndSettle();
    expect(_board(tester).demo, isFalse);
    expect(_board(tester).active, isFalse);
    expect(_board(tester).lanes, isEmpty);
    expect(_board(tester).selected, isNull);
    expect(find.text('tiktok.com'), findsNothing);
    expect(demand.wanted, isFalse);
    expect(c.read(requestsProvider), same(real));
  });

  testWidgets('reconnecting replaces the demo with a new live snapshot', (
    tester,
  ) async {
    final c = await _show(tester);
    c.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('演示流量'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(_board(tester).demo, isTrue);
    expect(c.read(connectionBookProvider).demand.wanted, isFalse);
    await tester.tap(find.text('tiktok.com').first);
    await tester.pump();
    c.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(_board(tester).demo, isFalse);
    expect(_board(tester).selected, isNull);
    expect(find.text('tiktok.com'), findsNothing);
    expect(find.text('London'), findsOneWidget);
    expect(c.read(connectionBookProvider).demand.wanted, isTrue);
  });

  testWidgets(
    'selecting a lane shows the reported chain and filtering clears unrelated detail',
    (tester) async {
      await _show(tester);
      expect(_board(tester).lanes, hasLength(4));
      expect(find.byType(FlowCanvas), findsOneWidget);
      await tester.tap(find.text('London').first);
      await tester.pump();
      expect(_board(tester).selected?.target, 'video.example');
      expect(find.text('AUTO → UK → London'), findsOneWidget);
      expect(find.textContaining('192.0.2.1'), findsOneWidget);
      await tester.tap(find.text('直连').first);
      await tester.pump();
      expect(_board(tester).lanes.single.route.target, 'local.example');
      expect(_board(tester).selected, isNull);
      await tester.tap(find.text('代理').first);
      await tester.pump();
      expect(_board(tester).lanes, hasLength(2));
      expect(find.text('AUTO → UK → London'), findsNothing);
    },
  );

  testWidgets(
    'pause freezes the snapshot and releases counters until resumed',
    (tester) async {
      final c = await _show(tester);
      final demand = c.read(connectionBookProvider).demand;
      expect(demand.wanted, isTrue);
      c.read(requestsProvider.notifier).updateTraffic({
        1: (upload: 100, download: 2048),
      });
      await tester.pump(const Duration(milliseconds: 220));
      final data = _board(tester).snapshot;
      expect((data.upRate, data.downRate), (100, 2048));
      await tester.tap(find.text('暂停画面'));
      await tester.pump();
      expect(_board(tester).paused, isTrue);
      expect(demand.wanted, isFalse);
      c.read(requestsProvider.notifier).addRequests([
        _wire(5, 'late.example', ['Paris']),
      ]);
      await tester.pump(const Duration(seconds: 2));
      expect(_board(tester).snapshot, same(data));
      expect(find.text('Paris'), findsNothing);
      await tester.tap(find.text('恢复实时'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Paris'), findsOneWidget);
      expect(demand.wanted, isTrue);
      expect(_board(tester).snapshot.downRate, 0);
      await tester.pumpWidget(const SizedBox());
      expect(demand.wanted, isFalse);
    },
  );

  testWidgets('traffic animates without rebuilding the board for every frame', (
    tester,
  ) async {
    final c = await _show(tester);
    c.read(requestsProvider.notifier).updateTraffic({
      2: (upload: 2000000, download: 10000),
    });
    await tester.pump(const Duration(milliseconds: 230));
    final board = _board(tester);
    final canvas = tester.widget<FlowCanvas>(find.byType(FlowCanvas));
    expect(board.snapshot.upRate, 2000000);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(_board(tester), same(board));
      expect(tester.widget<FlowCanvas>(find.byType(FlowCanvas)), same(canvas));
    }
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.tap(find.text('暂停画面'));
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('selecting a busy lane reveals its row in a long desktop list', (
    tester,
  ) async {
    final c = await _show(tester, width: 1120, reduced: true);
    final log = c.read(requestsProvider.notifier);
    log.addRequests([
      for (var i = 5; i <= 100; i++)
        _wire(i, 'client$i.example', ['Relay $i', 'Auto']),
    ]);
    await tester.pump(const Duration(milliseconds: 220));
    log.updateTraffic({7: (upload: 8192, download: 1048576)});
    await tester.pump(const Duration(milliseconds: 220));
    final target = find.text('client7.example').hitTestable();
    expect(target, findsOneWidget);
    await tester.tap(target);
    await tester.pumpAndSettle();
    expect(find.text('Auto → Relay 7'), findsOneWidget);
    expect(target, findsNWidgets(2));
    await tester.tap(target.last);
    await tester.pumpAndSettle();
    expect(_board(tester).selected, isNull);
  });

  testWidgets('selecting a row below the initial graph reveals its full path', (
    tester,
  ) async {
    final c = await _show(tester, reduced: true);
    c.read(requestsProvider.notifier).addRequests([
      for (var i = 5; i < 24; i++)
        _wire(i, 'client$i.example', ['Relay $i', 'Auto']),
    ]);
    await tester.pump(const Duration(milliseconds: 240));
    await tester.dragUntilVisible(
      find.text('client7.example'),
      find.text('client23.example').last,
      const Offset(0, -360),
      continuous: true,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('client7.example').last);
    await tester.pumpAndSettle();
    expect(_board(tester).selected?.target, 'client7.example');
    expect(_board(tester).lanes.any((f) => f.route.exit == 'Relay 7'), isTrue);
    expect(find.text('Auto → Relay 7'), findsOneWidget);
  });

  testWidgets(
    'a visible desktop window stays live without focus and stops when hidden',
    (tester) async {
      final c = await _show(tester, reduced: true);
      final demand = c.read(connectionBookProvider).demand;
      final lifecycle = tester.binding.handleAppLifecycleStateChanged;
      addTearDown(() => lifecycle(AppLifecycleState.resumed));
      lifecycle(AppLifecycleState.inactive);
      c.read(requestsProvider.notifier).updateTraffic({
        1: (upload: 50, download: 5100),
      });
      await tester.pump(const Duration(milliseconds: 230));
      expect(demand.wanted, isTrue);
      expect(_board(tester).snapshot.downRate, 5100);
      lifecycle(AppLifecycleState.hidden);
      expect(demand.wanted, isFalse);
      lifecycle(AppLifecycleState.inactive);
      lifecycle(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 230));
      expect(demand.wanted, isTrue);
      expect(_board(tester).snapshot.downRate, 0);
    },
    skip: !(Platform.isWindows || Platform.isMacOS || Platform.isLinux),
  );

  testWidgets(
    'small displays and large text stay readable with reduced motion',
    (tester) async {
      final c = await _show(tester, width: 320, reduced: true, textScale: 1.5);
      c.read(requestsProvider.notifier).updateTraffic({
        2: (upload: 356800, download: 90000000),
      });
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();
      expect(_board(tester).snapshot.downRate, 90000000);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
