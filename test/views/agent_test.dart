import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/agent.dart';
import 'package:fl_clash/views/agent_composer.dart';
import 'package:fl_clash/views/agent_routes.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/added_rules_page.dart';
import '../helpers/database.dart';
import '../helpers/test_app.dart';
import '../helpers/test_database_providers.dart';

class _Setup extends SetupAction {
  bool reject = false;
  int applied = 0;
  bool failFirst = false;
  bool failAll = false;
  bool unverified = false;
  bool throwFirst = false;
  bool forced = false;
  Future<void> Function()? onApply;
  final modes = <Mode>[];
  List<Rule> checked = [];

  @override
  Future<void> previewExtraRules(int profileId, List<Rule> rules) async {
    checked = rules;
    if (reject) throw const FormatException();
  }

  @override
  Future<bool> applyProfile({bool silence = false, bool force = false}) async {
    applied++;
    forced = force;
    if (applied == 1) {
      await onApply?.call();
      if (throwFirst) throw const FormatException();
      if (failFirst) return false;
    }
    return !failAll;
  }

  @override
  Future<bool> inputsApplied() async => !unverified || applied > 1;

  @override
  void changeMode(Mode mode) {
    modes.add(mode);
    super.changeMode(mode);
  }
}

const _profile = Profile(
  id: 1,
  label: 'Work',
  autoUpdateDuration: Duration.zero,
);
const _config = ClashConfig(
  proxyGroups: [
    ProxyGroup(id: 1, name: 'London', type: GroupType.Selector),
    ProxyGroup(id: 2, name: 'US', type: GroupType.Selector),
    ProxyGroup(id: 3, name: 'Tokyo', type: GroupType.Selector),
  ],
);

Future<_Setup> _pump(
  WidgetTester tester,
  Widget child, {
  double width = 420,
  ClashConfig config = _config,
  bool hasProfile = true,
}) async {
  final setup = _Setup();
  final container = containerFor(
    tester,
    size: Size(width, 920),
    profiles: [if (hasProfile) _profile],
    overrides: [
      currentProfileIdProvider.overrideWithBuild((_, _) => 1),
      profileRulesProvider.overrideWith2((_) => TestProfileRules()),
      setupActionProvider.overrideWith(() => setup),
      clashConfigProvider(1).overrideWithValue(AsyncData(config)),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(child: child),
    ),
  );
  await tester.pumpAndSettle();
  return container.read(setupActionProvider.notifier) as _Setup;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('typing shows a draft and the keyboard shortcut only previews', (
    tester,
  ) async {
    final setup = await _pump(tester, const AgentHome(), width: 1060);
    await tester.enterText(find.byType(TextField).first, 'TikTok via UK');
    await tester.pump();
    expect(find.text('Try example'), findsNothing);
    expect(find.text('Route draft'), findsOneWidget);
    expect(find.text('UK'), findsOneWidget);
    expect(find.text('Apply now'), findsNothing);
    final modifier = system.isMacOS
        ? LogicalKeyboardKey.metaLeft
        : LogicalKeyboardKey.controlLeft;
    await tester.sendKeyDownEvent(modifier);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(modifier);
    await tester.pumpAndSettle();
    expect(find.text('TikTok → London'), findsOneWidget);
    expect(find.text('Apply now'), findsOneWidget);
    expect(setup.applied, 0);
  });

  testWidgets('desktop example opens a side-by-side review without saving', (
    tester,
  ) async {
    final setup = await _pump(tester, const AgentHome(), width: 1140);
    final input = find.byType(TextField).first;
    final map = find.byType(AgentRouteMap);
    expect(
      tester.getTopLeft(map).dx,
      greaterThan(tester.getTopRight(input).dx),
    );
    await _tap(tester, 'Try example');
    final request = tester.widget<TextField>(input).controller!.text;
    expect(request, contains('TikTok'));
    final london = find.text('TikTok → London');
    expect(
      tester.getTopLeft(london).dx,
      greaterThan(tester.getTopRight(input).dx),
    );
    expect(find.text('Apply now'), findsOneWidget);
    expect(setup.applied, 0);

    tester.view.physicalSize = const Size(380, 920);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(london).dy,
      greaterThan(tester.getBottomLeft(input).dy),
    );
    expect(tester.widget<TextField>(input).controller!.text, request);
    await tester.enterText(input, 'Muse via US');
    await tester.pumpAndSettle();
    expect(find.text('Apply now'), findsNothing);
    expect(setup.applied, 0);
  });

  testWidgets('an unbound draft shows destinations but cannot apply them', (
    tester,
  ) async {
    final setup = await _pump(tester, const AgentHome(), hasProfile: false);
    await tester.enterText(find.byType(TextField).first, 'TikTok via UK');
    await _tap(tester, 'Preview');
    final map = tester.widget<AgentRouteMap>(find.byType(AgentRouteMap));
    expect(map.hint, contains('Select a profile'));
    expect(map.routes.single.destination, 'UK');
    expect(find.text('Apply now'), findsNothing);
    expect(setup.applied, 0);
  });

  testWidgets('local routing previews, validates, applies and undoes a batch', (
    tester,
  ) async {
    final db = useTestDatabase();
    await db.profilesDao.putAll([_profile.toCompanion()]);
    final setup = await _pump(tester, const AgentHome());
    await tester.enterText(
      find.byType(TextField).first,
      '抖音直连，TikTok 走英国\nMuse 走美国，Pornhub 走日本',
    );
    await _tap(tester, 'Preview');
    expect(find.text('TikTok → London'), findsOneWidget);
    expect(find.text('Muse → US'), findsOneWidget);
    expect(find.byType(FormRowTextField), findsNothing);
    expect(find.textContaining('GEOSITE,tiktok,London'), findsNothing);
    await _tap(tester, 'Rules details');
    expect(find.textContaining('GEOSITE,tiktok,London'), findsOneWidget);
    expect(find.textContaining('DOMAIN-SUFFIX,muse.ai,US'), findsOneWidget);
    final query = db.rulesDao.queryProfileRules(1);
    expect(await query.get(), isEmpty);
    setup.reject = true;
    await _tap(tester, 'Apply now');
    expect(setup.checked, hasLength(4));
    expect(setup.applied, 0);
    expect(await query.get(), isEmpty);
    setup.reject = false;
    await _tap(tester, 'Apply now');
    expect(setup.applied, 1);
    expect(find.textContaining('Saved and verified'), findsOneWidget);
    expect((await query.get()).map((r) => r.rawValue), [
      'GEOSITE,douyin,DIRECT',
      'GEOSITE,tiktok,London',
      'DOMAIN-SUFFIX,muse.ai,US',
      'GEOSITE,pornhub,Tokyo',
    ]);
    await _tap(tester, 'Undo');
    expect(await query.get(), isEmpty);
    expect(setup.applied, 2);
  });

  testWidgets('unrecognized services need a domain before applying', (
    tester,
  ) async {
    final setup = await _pump(tester, const AgentHome(), width: 340);
    await tester.enterText(find.byType(TextField).first, 'Mystery via US');
    await _tap(tester, 'Preview');
    expect(find.text('Apply now'), findsNothing);
    await tester.enterText(find.byType(FormRowTextField), '*.com');
    await tester.pumpAndSettle();
    expect(find.text('Apply now'), findsNothing);
    await tester.enterText(find.byType(FormRowTextField), 'mystery.example');
    await tester.pumpAndSettle();
    expect(find.text('Apply now'), findsOneWidget);
    expect(find.textContaining('mystery.example'), findsWidgets);
    await _tap(tester, 'Cancel');
    expect(find.text('Apply now'), findsNothing);
    expect(setup.applied, 0);
  });

  testWidgets(
    'a local MCP draft passes through review before the first write',
    (tester) async {
      final db = useTestDatabase();
      await db.profilesDao.putAll([_profile.toCompanion()]);
      final setup = await _pump(tester, const AgentHome());
      String? clipboard;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await _tap(tester, 'Receive drafts via MCP');
      expect(find.text('Disabled'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('Start'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pumpAndSettle();
      await _tap(tester, 'Copy MCP configuration with token');
      final config = jsonDecode(clipboard!)['mcpServers']['flclash'];
      const sample = '抖音直连，TikTok 走英国，Muse 走美国，Pornhub 走日本';
      final code = await tester.runAsync(() async {
        final old = HttpOverrides.current;
        HttpOverrides.global = null;
        final client = HttpClient()..findProxy = (_) => 'DIRECT';
        try {
          final req = await client.postUrl(Uri.parse(config['url'] as String));
          req.headers.contentType = ContentType.json;
          req.headers.set(
            'Authorization',
            config['headers']['Authorization'] as String,
          );
          req.add(
            utf8.encode(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': 1,
                'method': 'tools/call',
                'params': {
                  'name': 'propose_routes',
                  'arguments': {'routes': sample},
                },
              }),
            ),
          );
          final res = await req.close().timeout(const Duration(seconds: 5));
          await res.drain<void>();
          return res.statusCode;
        } finally {
          client.close(force: true);
          HttpOverrides.global = old;
        }
      });
      expect(code, 200);
      await tester.pumpAndSettle();
      expect(find.text(sample), findsOneWidget);
      await _tap(tester, 'Preview');
      expect(find.text('Muse → US'), findsOneWidget);
      expect(setup.applied, 0);
      final query = db.rulesDao.queryProfileRules(1);
      expect(await query.get(), isEmpty);
      await _tap(tester, 'Apply now');
      expect(await query.get(), hasLength(4));
      await _tap(tester, 'Undo');
      expect(await query.get(), isEmpty);
    },
  );

  testWidgets('ambiguous targets require choosing an actual group', (
    tester,
  ) async {
    final db = useTestDatabase();
    await db.profilesDao.putAll([_profile.toCompanion()]);
    const config = ClashConfig(
      proxyGroups: [
        ProxyGroup(id: 1, name: 'UK 01', type: GroupType.Selector),
        ProxyGroup(id: 2, name: 'UK 02', type: GroupType.Selector),
      ],
    );
    final setup = await _pump(tester, const AgentHome(), config: config);
    await tester.enterText(find.byType(TextField).first, 'TikTok via UK');
    await _tap(tester, 'Preview');
    expect(find.text('Apply now'), findsNothing);
    await _tap(tester, 'TikTok → UK');
    await _tap(tester, 'UK 02');
    expect(find.text('TikTok → UK 02'), findsOneWidget);
    await _tap(tester, 'Apply now');
    expect(setup.checked.single.rawValue, 'GEOSITE,tiktok,UK 02');
    expect(
      (await db.rulesDao.queryProfileRules(1).get()).single.ruleTarget,
      'UK 02',
    );
  });

  testWidgets('no selected profile leaves local routing read-only', (
    tester,
  ) async {
    final setup = await _pump(tester, const AgentHome(), hasProfile: false);
    await tester.enterText(find.byType(TextField).first, '抖音直连');
    await _tap(tester, 'Preview');
    expect(find.text('Apply now'), findsNothing);
    expect(setup.applied, 0);
  });

  testWidgets(
    'updated source invalidates preview but group navigation does not',
    (tester) async {
      final setup = await _pump(tester, const AgentHome());
      final profiles = globalState.container.read(profilesProvider.notifier);
      await tester.enterText(find.byType(TextField).first, 'TikTok via UK');
      await _tap(tester, 'Preview');
      profiles.put(_profile.copyWith(currentGroupName: 'London'));
      await tester.pumpAndSettle();
      expect(find.text('Apply now'), findsOneWidget);
      profiles.put(_profile.copyWith(lastUpdateDate: DateTime.utc(2026, 1, 1)));
      await tester.pumpAndSettle();
      expect(find.text('Apply now'), findsNothing);
      expect(find.textContaining('profile or mode changed'), findsOneWidget);
      expect(setup.applied, 0);
    },
  );

  testWidgets('undo switches back to global mode including its current group', (
    tester,
  ) async {
    final db = useTestDatabase();
    await db.profilesDao.putAll([_profile.toCompanion()]);
    final setup = await _pump(tester, const AgentHome());
    setup.changeMode(Mode.global);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'Muse via US');
    await _tap(tester, 'Preview');
    await _tap(tester, 'Apply now');
    final container = globalState.container;
    container
        .read(profilesProvider.notifier)
        .put(_profile.copyWith(currentGroupName: 'US'));
    await tester.pumpAndSettle();
    await _tap(tester, 'Undo');
    expect(container.read(patchClashConfigProvider).mode, Mode.global);
    expect(container.read(currentProfileProvider)?.currentGroupName, 'GLOBAL');
    expect(await db.rulesDao.queryProfileRules(1).get(), isEmpty);
    expect(setup.applied, 2);
  });

  for (final failure in ['false', 'unverified', 'throw', 'recovery']) {
    testWidgets('reload failure ($failure) recovers the saved rules and mode', (
      tester,
    ) async {
      final db = useTestDatabase();
      await db.profilesDao.putAll([_profile.toCompanion()]);
      final setup = await _pump(tester, const AgentHome());
      setup.changeMode(Mode.direct);
      setup.failFirst = failure == 'false';
      setup.unverified = failure == 'unverified';
      setup.throwFirst = failure == 'throw';
      setup.failAll = failure == 'recovery';
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'TikTok via UK');
      await _tap(tester, 'Preview');
      await _tap(tester, 'Apply now');
      expect(await db.rulesDao.queryProfileRules(1).get(), isEmpty);
      expect(setup.applied, 2);
      expect(setup.forced, isTrue);
      expect(setup.modes, [Mode.direct, Mode.rule, Mode.direct]);
      expect(find.text('Undo'), findsNothing);
      expect(find.text('Apply now'), findsOneWidget);
      expect(
        find.textContaining(
          failure == 'recovery'
              ? 'Could not verify'
              : 'Previous rules and mode restored',
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('a concurrent mode change prevents automatic recovery', (
    tester,
  ) async {
    final db = useTestDatabase();
    await db.profilesDao.putAll([_profile.toCompanion()]);
    final setup = await _pump(tester, const AgentHome());
    setup.failFirst = true;
    setup.onApply = () async => setup.changeMode(Mode.direct);
    await tester.enterText(find.byType(TextField).first, 'TikTok via UK');
    await _tap(tester, 'Preview');
    await _tap(tester, 'Apply now');
    expect(await db.rulesDao.queryProfileRules(1).get(), hasLength(1));
    expect(setup.applied, 1);
    expect(find.textContaining('reloading failed'), findsOneWidget);
    await _tap(tester, 'Undo');
    expect(find.textContaining('changed'), findsOneWidget);
    expect(await db.rulesDao.queryProfileRules(1).get(), hasLength(1));
  });

  testWidgets(
    'the model form saves only URL and model and clears a key on host change',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await preferences.rebind();
      await _pump(tester, const AgentView(), width: 900);
      await _tap(tester, 'Set up a model');
      final fields = find.byType(FormRowTextField);
      await tester.enterText(fields.at(0), 'http://outside.example/v1');
      await tester.enterText(fields.at(1), 'demo');
      await tester.enterText(fields.at(2), 'old-key');
      await _tap(tester, 'Save');
      expect(find.textContaining('Use HTTPS'), findsOneWidget);
      await tester.enterText(fields.at(0), 'https://example.org/v1');
      expect(
        tester.widget<FormRowTextField>(fields.at(2)).controller!.text,
        isEmpty,
      );
      await tester.enterText(fields.at(2), 'new-key');
      await _tap(tester, 'Save');
      expect(await preferences.getAgentModel(), [
        'https://example.org/v1',
        'demo',
      ]);
      expect(find.text('demo'), findsOneWidget);
      expect(find.text('example.org'), findsOneWidget);
    },
  );
}
