import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/features/agent/routing.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/database.dart';

const _groups = {'🇬🇧 UK 01', '🇺🇸 Premium', 'Tokyo', 'DIRECT'};

List<Rule> _four() {
  final rows = RouteIntent.parse('抖音直连，TikTok 走英国\\\nMuse 走美国，Pornhub 走日本\\');
  expect(rows, hasLength(4));
  expect(rows[2].site, isNull);
  return [
    for (final row in rows)
      row.rule(
        row.service == 'Muse' ? 'muse.example' : row.domain,
        row.suggest(_groups)!,
        _groups,
      ),
  ];
}

void main() {
  test('routes four services separately and never guesses a Muse domain', () {
    expect(_four().map((r) => r.rawValue), [
      'GEOSITE,douyin,DIRECT',
      'GEOSITE,tiktok,🇬🇧 UK 01',
      'DOMAIN-SUFFIX,muse.example,🇺🇸 Premium',
      'GEOSITE,pornhub,Tokyo',
    ]);
    expect(
      () => const RouteIntent('Muse', 'US').rule('', 'Tokyo', _groups),
      throwsFormatException,
    );
  });

  test('handles domain names, arrows and English route instructions', () {
    final intents = RouteIntent.parse(
      'example.ORG via US; GitHub → DIRECT, YouTube direct',
    );
    expect(intents.first.domain, 'example.org');
    expect(intents.map((e) => e.suggest(_groups)), [
      '🇺🇸 Premium',
      'DIRECT',
      'DIRECT',
    ]);
  });

  test('missing, mixed and ambiguous groups require a choice', () {
    const intent = RouteIntent('TikTok', '英国');
    expect(intent.suggest(['UK 1', 'UK 2']), isNull);
    expect(intent.suggest(['UK / US']), isNull);
    expect(intent.suggest(['Australia']), isNull);
    expect(intent.suggest(['London']), 'London');
    expect(intent.suggest(['UK,REJECT']), isNull);
    expect(() => intent.rule('', 'Other', _groups), throwsFormatException);
    expect(
      () => intent.rule('', 'UK,REJECT', {'UK,REJECT'}),
      throwsFormatException,
    );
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
