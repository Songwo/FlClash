import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/agent.dart';
import 'package:fl_clash/views/agent_routes.dart';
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
  List<Rule> checked = [];

  @override
  Future<void> previewExtraRules(int profileId, List<Rule> rules) async {
    checked = rules;
    if (reject) throw const FormatException();
  }

  @override
  Future<bool> applyProfile({bool silence = false, bool force = false}) async {
    applied++;
    return true;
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
}) async {
  final setup = _Setup();
  final container = containerFor(
    tester,
    size: Size(width, 920),
    profiles: [_profile],
    overrides: [
      currentProfileIdProvider.overrideWithBuild((_, _) => 1),
      profileRulesProvider.overrideWith2((_) => TestProfileRules()),
      setupActionProvider.overrideWith(() => setup),
      clashConfigProvider(1).overrideWithValue(const AsyncData(_config)),
    ],
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(child: child),
    ),
  );
  await tester.pumpAndSettle();
  return setup;
}

Future<void> _tap(WidgetTester tester, String text) async {
  final target = find.text(text).last;
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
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
    expect(find.textContaining('GEOSITE,tiktok,London'), findsOneWidget);
    expect(find.text('Apply now'), findsNothing);
    await tester.enterText(find.byType(FormRowTextField), 'muse.example');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('DOMAIN-SUFFIX,muse.example,US'),
      findsOneWidget,
    );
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
    expect(await query.get(), hasLength(4));
    await _tap(tester, 'Undo');
    expect(await query.get(), isEmpty);
    expect(setup.applied, 2);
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
