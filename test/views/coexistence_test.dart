import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/network_guard.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/views/coexistence.dart';
import 'package:fl_clash/widgets/config_item.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/added_rules_page.dart';
import '../helpers/test_app.dart';

const _office = NetworkLink(
  name: 'Office demo',
  description: 'WireGuard Tunnel',
  routes: ['10.0.0.0/8'],
  dns: ['10.0.0.53'],
);
const _lab = NetworkLink(
  name: 'Lab demo',
  description: 'WireGuard Tunnel #2',
  routes: ['10.2.3.0/24'],
);
const _other = NetworkLink(
  name: 'VPN',
  description: 'sing-tun Tunnel',
  routes: ['0.0.0.0/0'],
);

Future<ProviderContainer> _pump(
  WidgetTester tester,
  InspectNetwork probe,
) async {
  final container = containerFor(
    tester,
    size: const Size(480, 960),
    overrides: [
      inspectNetworkProvider.overrideWithValue(probe),
      isDeveloperBuildProvider.overrideWithValue(false),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const TestApp(locale: Locale('zh'), child: CoexistenceView()),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets(
    'survey can be expanded locally, fails closed and recovers on retry',
    (tester) async {
      var scans = 0;
      final container = await _pump(tester, (device) async {
        scans++;
        if (scans == 2) throw StateError('private path');
        return NetworkGuard.inspect([
          _office,
          _lab,
          if (scans == 1) _other,
        ], device: device);
      });
      expect(find.textContaining('另一个隧道'), findsOneWidget);
      expect(find.text('VPN'), findsNothing);
      expect(find.textContaining('10.0.0.53'), findsNothing);
      expect(container.read(protectedNetworkProvider), isNull);
      await tester.tap(find.text('展开'));
      await tester.pumpAndSettle();
      expect(find.text('VPN'), findsOneWidget);
      expect(find.textContaining('10.0.0.53'), findsOneWidget);
      await tester.tap(find.text('重新检测'));
      await tester.pumpAndSettle();
      expect(find.textContaining('无法读取'), findsOneWidget);
      expect(find.textContaining('private path'), findsNothing);
      await tester.tap(find.text('重新检测'));
      await tester.pumpAndSettle();
      expect(find.textContaining('可以与 WireGuard'), findsOneWidget);
      expect(find.textContaining('嵌套网段'), findsOneWidget);
      expect(
        tester.getBottomLeft(find.textContaining('嵌套网段')).dy,
        lessThan(tester.getTopLeft(find.textContaining('未公布 DNS')).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a user can add and clear a DNS suffix for one named tunnel', (
    tester,
  ) async {
    final c = await _pump(
      tester,
      (device) async => NetworkGuard.inspect([_office], device: device),
    );
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('编辑'));
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(EditableText).last,
      'https://wrong.example/',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('通配符'), findsOneWidget);
    await tester.enterText(
      find.byType(EditableText).last,
      ' OFFICE.EXAMPLE.  ',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(c.read(networkSurveyProvider)!.zones['office.example'], [
      '10.0.0.53',
    ]);
    expect(c.read(networkSettingProvider).wireGuardExceptions, {
      'Office demo': 'office.example',
    });
    expect(c.read(isStartProvider), isFalse);
    await tester.ensureVisible(find.text('编辑'));
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, '');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(c.read(networkSettingProvider).wireGuardExceptions, isEmpty);
    expect(c.read(networkSurveyProvider)!.zones, isEmpty);
  });

  testWidgets('arming selects only app preferences and never starts a tunnel', (
    tester,
  ) async {
    final container = await _pump(
      tester,
      (device) async => NetworkGuard.inspect([_office], device: device),
    );
    final enabled = container.listen(networkSettingProvider, (_, _) {});
    addTearDown(enabled.close);
    container.read(setupActionProvider.notifier).changeMode(Mode.direct);
    final prior = container.read(networkSettingProvider);
    expect(container.read(isStartProvider), isFalse);
    await tester.tap(find.byType(ConfigToggleItem));
    await tester.pumpAndSettle();
    expect(container.read(networkSettingProvider).smartCoexistence, isTrue);
    expect(container.read(protectedNetworkProvider)?.ready, true);
    expect(container.read(patchClashConfigProvider).tun.enable, isTrue);
    expect(container.read(patchClashConfigProvider).mode, Mode.rule);
    expect(container.read(proxyStateProvider).systemProxy, isFalse);
    expect(container.read(configInputsProvider).guard?.servers, ['10.0.0.53']);
    expect(container.read(isStartProvider), isFalse);
    await tester.tap(find.byType(ConfigToggleItem));
    await tester.pumpAndSettle();
    expect(container.read(protectedNetworkProvider), isNull);
    expect(container.read(patchClashConfigProvider).tun.enable, isFalse);
    expect(container.read(patchClashConfigProvider).mode, Mode.direct);
    expect(container.read(networkSettingProvider), prior);
  }, skip: !Platform.isWindows);

  test(
    'simultaneous preflights share a scan and a changed adapter ignores older results',
    () async {
      final slow = Completer<NetworkGuard>();
      var calls = 0;
      final container = ProviderContainer(
        overrides: [
          inspectNetworkProvider.overrideWithValue((device) async {
            if (++calls == 1) return slow.future;
            return NetworkGuard.inspect([_office], device: device);
          }),
        ],
      );
      addTearDown(container.dispose);
      final survey = container.read(networkSurveyProvider.notifier);
      final first = survey.refresh();
      final duplicate = survey.refresh();
      expect(calls, 1);
      container
          .read(patchClashConfigProvider.notifier)
          .update((c) => c.copyWith.tun(device: 'new'));
      expect((await survey.refresh()).ready, isTrue);
      slow.complete(const NetworkGuard.unavailable());
      await Future.wait([first, duplicate]);
      expect(calls, 2);
      expect(container.read(networkSurveyProvider)?.ready, isTrue);
    },
  );
}
