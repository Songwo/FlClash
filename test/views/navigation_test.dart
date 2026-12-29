import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/pages/home.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/agent_routes.dart';
import 'package:fl_clash/views/connection/flow_board.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/added_rules_page.dart';
import '../helpers/test_app.dart';

void main() {
  testWidgets('the sidebar opens both pages and keeps the unsaved request', (
    tester,
  ) async {
    final pages = navigation.getItems().where(
      (item) =>
          item.label == PageLabel.agent || item.label == PageLabel.liveFlows,
    );
    final container = containerFor(
      tester,
      profiles: [],
      overrides: [
        navigationItemsStateProvider.overrideWithValue(
          NavigationItemsState(value: pages.toList()),
        ),
        isStartProvider.overrideWithValue(false),
      ],
    );
    container.read(currentPageLabelProvider.notifier).toPage(PageLabel.agent);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: HomePage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AgentHome), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'TikTok via UK');
    await tester.pump();
    Future<void> open(String title) async {
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationSidebar),
          matching: find.text(title),
        ),
      );
      await tester.pumpAndSettle();
    }

    await open('Live traffic');
    expect(container.read(currentPageLabelProvider), PageLabel.liveFlows);
    expect(tester.widget<FlowBoard>(find.byType(FlowBoard)).active, isFalse);
    await open('AI Agent');
    expect(container.read(currentPageLabelProvider), PageLabel.agent);
    expect(find.text('TikTok via UK'), findsOneWidget);
    expect(find.text('Apply now'), findsNothing);
  });

  testWidgets('no navigation view carries a global key of its own', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (value) {
          context = value;
          return const SizedBox();
        },
      ),
    );

    final items = navigation.getItems(openLogs: true, hasProxies: true);

    for (final item in items) {
      expect(item.builder(context).key, isNot(isA<GlobalKey>()));
    }
  });

  List<PageLabel> labelsFor(
    NavigationItemMode mode, {
    bool capturing = false,
    bool trafficStatistics = true,
  }) => [
    for (final item in navigation.getItems(
      openLogs: true,
      hasProxies: true,
      capturing: capturing,
      trafficStatistics: trafficStatistics,
    ))
      if (item.modes.contains(mode)) item.label,
  ];

  test('the desktop sidebar lists requests before proxies while HTTP is '
      'captured, and after profiles otherwise', () {
    expect(labelsFor(NavigationItemMode.desktop), [
      PageLabel.dashboard,
      PageLabel.agent,
      PageLabel.liveFlows,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.requests,
      PageLabel.logs,
      PageLabel.usage,
      PageLabel.tools,
    ]);
    expect(labelsFor(NavigationItemMode.desktop, capturing: true), [
      PageLabel.dashboard,
      PageLabel.agent,
      PageLabel.liveFlows,
      PageLabel.requests,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.logs,
      PageLabel.usage,
      PageLabel.tools,
    ]);
  });

  test('agent and live traffic shortcuts are desktop-only destinations', () {
    for (final mode in NavigationItemMode.values) {
      for (final label in [PageLabel.agent, PageLabel.liveFlows]) {
        expect(
          labelsFor(mode).contains(label),
          mode == NavigationItemMode.desktop,
          reason: '$mode, $label',
        );
      }
    }
  });

  test('logs sit in the desktop sidebar and the mobile tools list', () {
    for (final mode in NavigationItemMode.values) {
      expect(
        labelsFor(mode).contains(PageLabel.logs),
        mode == NavigationItemMode.desktop || mode == NavigationItemMode.more,
        reason: '$mode',
      );
    }
  });

  test('usage leaves the desktop sidebar while traffic statistics are off', () {
    for (final mode in NavigationItemMode.values) {
      expect(
        labelsFor(mode).contains(PageLabel.usage),
        mode == NavigationItemMode.desktop || mode == NavigationItemMode.more,
        reason: 'recording, $mode',
      );
      expect(
        labelsFor(mode, trafficStatistics: false).contains(PageLabel.usage),
        mode == NavigationItemMode.more,
        reason: 'not recording, $mode',
      );
    }
  });

  test('requests leaves the tools list for the mobile bar only while HTTP '
      'is captured', () {
    expect(labelsFor(NavigationItemMode.mobile), [
      PageLabel.dashboard,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.tools,
    ]);
    expect(
      labelsFor(NavigationItemMode.moreFull),
      contains(PageLabel.requests),
    );

    expect(labelsFor(NavigationItemMode.mobile, capturing: true), [
      PageLabel.dashboard,
      PageLabel.requests,
      PageLabel.proxies,
      PageLabel.profiles,
      PageLabel.tools,
    ]);
    expect(
      labelsFor(NavigationItemMode.moreFull, capturing: true),
      isNot(contains(PageLabel.requests)),
    );
  });
}
