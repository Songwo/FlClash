import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/features/agent/routing.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/database.dart';

const _groups = {'🇬🇧 UK 01', '🇺🇸 Premium', 'Tokyo', 'DIRECT'};

String? _suggest(RouteIntent intent, Iterable<String> groups) =>
    RouteTargets(groups, const []).suggest(intent.destination);

List<Rule> _four() {
  final rows = RouteIntent.parse('抖音直连，TikTok 走英国\\\nMuse 走美国，Pornhub 走日本\\');
  expect(rows, hasLength(4));
  expect(rows[2].domain, 'muse.ai');
  return [
    for (final row in rows)
      row.rule(row.domain, _suggest(row, _groups)!, _groups),
  ];
}

void main() {
  test('routes the entire four-service request without manual input', () {
    expect(_four().map((r) => r.rawValue), [
      'GEOSITE,douyin,DIRECT',
      'GEOSITE,tiktok,🇬🇧 UK 01',
      'DOMAIN-SUFFIX,muse.ai,🇺🇸 Premium',
      'GEOSITE,pornhub,Tokyo',
    ]);
    expect(
      () => const RouteIntent('Unknown', 'US').rule('', 'Tokyo', _groups),
      throwsFormatException,
    );
  });

  test('preserves explicit precedence above catch-all and parent suffixes', () {
    final broad = Rule.parse('DOMAIN-SUFFIX,muse.ai,US');
    final narrow = Rule.parse('DOMAIN-SUFFIX,api.muse.ai,JP');
    final plan = RuleBatch.plan(1, [], [broad, narrow]);
    expect(plan.additions.map((r) => r.content), ['api.muse.ai', 'muse.ai']);
    expect(
      RuleBatch.plan(1, plan.additions, [broad, narrow]).additions,
      isEmpty,
    );
    final hidden = RuleBatch.plan(
      1,
      [
        Rule.parse('MATCH,DIRECT').copyWith(order: 'a0'),
        broad.copyWith(order: 'a1'),
      ],
      [broad],
    );
    expect(hidden.additions.single.rawValue, broad.rawValue);
    final same = RuleBatch.plan(
      1,
      [narrow.copyWith(order: 'a0')],
      [broad, narrow],
    );
    expect(same.additions.map((r) => r.rawValue), [
      narrow.rawValue,
      broad.rawValue,
    ]);
  });

  test('handles domain names, arrows and English route instructions', () {
    final intents = RouteIntent.parse(
      'example.ORG via US; GitHub → DIRECT, YouTube direct',
    );
    expect(intents.first.domain, 'example.org');
    expect(intents.map((e) => _suggest(e, _groups)), [
      '🇺🇸 Premium',
      'DIRECT',
      'DIRECT',
    ]);
  });

  test('missing, mixed and ambiguous groups require a choice', () {
    const intent = RouteIntent('TikTok', '英国');
    expect(_suggest(intent, ['UK 1', 'UK 2']), isNull);
    expect(_suggest(intent, ['UK / US']), isNull);
    expect(_suggest(intent, ['Australia']), isNull);
    expect(_suggest(intent, ['London']), 'London');
    expect(_suggest(intent, ['UK,REJECT']), isNull);
    expect(() => intent.rule('', 'Other', _groups), throwsFormatException);
    expect(
      () => intent.rule('', 'UK,REJECT', {'UK,REJECT'}),
      throwsFormatException,
    );
  });

  test('conversational Chinese, shared destinations and service aliases', () {
    final rows = RouteIntent.parse(
      '请帮我把抖音设为直连，Tik Tok 走英国节点，Meta Muse 用美国线路，'
      'YouTube 和 Netflix 走日本，Claude、ChatGPT、Gemini → US',
    );
    expect(rows.map((r) => r.site ?? r.domain), [
      'douyin',
      'tiktok',
      'muse.ai',
      'youtube',
      'netflix',
      'anthropic',
      'openai',
      'google-gemini',
    ]);
    expect(rows.map((r) => _suggest(r, _groups)), [
      'DIRECT',
      '🇬🇧 UK 01',
      '🇺🇸 Premium',
      'Tokyo',
      'Tokyo',
      '🇺🇸 Premium',
      '🇺🇸 Premium',
      '🇺🇸 Premium',
    ]);
    expect(RouteIntent.parse('抖音国际版走英国').single.site, 'tiktok');
    expect(RouteIntent.parse('ChatGPT and GitHub via UK'), hasLength(2));
  });

  test('suggests a single node only in the absence of a matching group', () {
    final targets = RouteTargets(
      ['Auto', 'US 01', 'US 02', 'UK/DE', '🇬🇧🇹🇭'],
      ['🇬🇧 London 01', 'US', 'Tokyo 1', 'Tokyo 2', '🇬🇧 剩余流量 1GB'],
    );
    expect(targets.suggest('英国'), '🇬🇧 London 01');
    expect(targets.suggest('日本'), isNull);
    expect(targets.candidates('日本'), ['Tokyo 1', 'Tokyo 2']);
    expect(targets.suggest('美国'), isNull);
    expect(targets.suggest('US'), isNull);
    expect(targets.candidates('美国'), ['US 01', 'US 02']);
    expect(targets.suggest('Tokyo 1'), 'Tokyo 1');
    expect(targets.suggest('英国或其他'), isNull);
    expect(targets.suggest('美国以外'), isNull);
    expect(targets.suggest('美国/英国'), isNull);
  });

  test('never infers a positive instruction from exclusions or negation', () {
    for (final text in [
      'TikTok 不要走美国',
      '不走美国',
      'GitHub 直连，别走英国',
      '抖音不用直连',
      'YouTube not via US',
      'Muse except via US',
      '抖音直连，TikTok → REJECT',
      'Netflix via PASS',
      'GitHub via TAILSCALE',
      'GitHub 走 GLOBAL',
      '抖音直连，Muse 走 US\u202e',
    ]) {
      expect(
        () => RouteIntent.parse(text),
        throwsFormatException,
        reason: text,
      );
    }
  });

  test('rejects incomplete batches, duplicates and unsafe suffixes', () {
    for (final input in [
      '',
      'TikTok 走英国, unknown',
      'TikTok 走英国 Muse 走美国',
      'TikTok via UK,' * 21,
    ]) {
      expect(
        () => RouteIntent.parse(input),
        throwsFormatException,
        reason: input,
      );
    }
    for (final input in [
      '*.com',
      'com',
      'example.com/x',
      '127.0.0.1',
      'bad..example',
      '-.example',
      'a.com,REJECT',
      'https://example.com',
    ]) {
      expect(RouteIntent.validDomain(input), isFalse);
    }
    final rules = _four();
    expect(
      () => RuleBatch.plan(1, [], [...rules, rules.first]),
      throwsFormatException,
    );
  });

  test('enumeration marks can delimit services or complete instructions', () {
    final rows = RouteIntent.parse('抖音直连、TikTok、YouTube 走英国、Muse 走美国');
    expect(rows.map((r) => r.destination), ['DIRECT', '英国', '英国', '美国']);
    expect(rows.map((r) => r.site ?? r.domain), [
      'douyin',
      'tiktok',
      'youtube',
      'muse.ai',
    ]);
    expect(() => RouteIntent.parse('TikTok 走英国、Muse'), throwsFormatException);
  });

  test('narrow services retain priority inside broader categories', () {
    for (final pair in [
      ('google', 'GEOSITE,youtube'),
      ('google', 'GEOSITE,google-gemini'),
      ('microsoft', 'GEOSITE,github'),
      ('meta-ai', 'DOMAIN-SUFFIX,muse.ai'),
      ('disney', 'GEOSITE,hulu'),
      ('x', 'GEOSITE,xai'),
    ]) {
      final parent = Rule.parse('GEOSITE,${pair.$1},UK');
      final child = Rule.parse('${pair.$2},US');
      final batch = RuleBatch.plan(1, [], [parent, child]);
      expect(batch.additions.map((r) => r.rawValue), [
        child.rawValue,
        parent.rawValue,
      ]);
      expect(
        RuleBatch.plan(1, batch.additions, [parent, child]).additions,
        isEmpty,
      );
    }
  });

  group('transactional profile rules', () {
    late Database db;
    late List<Rule> before;
    late RuleBatch batch;
    Future<List<Rule>> read() => db.rulesDao.queryProfileRules(1).get();

    setUp(() async {
      db = useTestDatabase();
      await db.profilesDao.putAll([
        const Profile(id: 1, autoUpdateDuration: Duration.zero).toCompanion(),
      ]);
      await db.rulesDao.putRule(
        Rule.parse('GEOSITE,tiktok,DIRECT').copyWith(order: 'a0'),
        profileId: 1,
      );
      await db.rulesDao.putRule(
        Rule.parse('MATCH,DIRECT').copyWith(order: 'a1'),
        profileId: 1,
      );
      before = await read();
      batch = RuleBatch.plan(1, before, _four());
    });

    test(
      'preview is inert, commit precedes the old rules, undo restores them',
      () async {
        expect(await read(), before);
        expect(await batch.commit(db, current: () => true), isTrue);
        expect(await read(), [...batch.additions, ...before]);
        expect(RuleBatch.plan(1, await read(), _four()).additions, isEmpty);
        expect(await batch.undo(db, current: () => true), isTrue);
        expect(await read(), before);
      },
    );

    test(
      'stale previews and mid-write profile switches cannot commit',
      () async {
        var calls = 0;
        await expectLater(
          batch.commit(db, current: () => calls++ == 0),
          throwsStateError,
        );
        expect(await read(), before);
        await db.rulesDao.delRules([before.first.id]);
        expect(await batch.commit(db, current: () => true), isFalse);
        expect(await read(), [before.last]);
      },
    );

    test('undo cannot remove an edited rule', () async {
      await batch.commit(db, current: () => true);
      final changed = batch.additions.first.copyWith(ruleTarget: 'Tokyo');
      await db.rulesDao.putRule(changed, profileId: 1);
      expect(await batch.undo(db, current: () => true), isFalse);
      expect((await read()).first, changed);
    });
  });
}
