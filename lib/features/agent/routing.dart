import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';

export 'intent.dart';
export 'targets.dart';

const _parentCategories = {
  'youtube': 'google',
  'google-gemini': 'google',
  'github': 'microsoft',
  'hulu': 'disney',
  'xai': 'x',
};

bool _covers(Rule parent, Rule child) {
  final name = parent.content?.toLowerCase();
  final target = child.content?.toLowerCase();
  if (name == null || target == null) return false;
  if (parent.ruleAction == RuleAction.GEOSITE) {
    if (child.ruleAction == RuleAction.GEOSITE) {
      return _parentCategories[target] == name;
    }
    return name == 'meta-ai' &&
        child.ruleAction == RuleAction.DOMAIN_SUFFIX &&
        (target == 'muse.ai' || target.endsWith('.muse.ai'));
  }
  return parent.ruleAction == RuleAction.DOMAIN_SUFFIX &&
      child.ruleAction == RuleAction.DOMAIN_SUFFIX &&
      target.endsWith('.$name');
}

Rule? previousMatch(List<Rule> rules, Rule proposed) => rules
    .where(
      (rule) =>
          rule.ruleAction == RuleAction.MATCH ||
          _covers(rule, proposed) ||
          (rule.ruleAction == proposed.ruleAction &&
              rule.content?.toLowerCase() == proposed.content),
    )
    .firstOrNull;

class RuleBatch {
  const RuleBatch._(this.profileId, this.before, this.additions);

  final int profileId;
  final List<Rule> before;
  final List<Rule> additions;

  factory RuleBatch.plan(int profileId, List<Rule> before, List<Rule> desired) {
    final seen = <(RuleAction, String?)>{};
    final needed = <Rule>[];
    for (final rule in desired) {
      if (!seen.add((rule.ruleAction, rule.content))) {
        throw const FormatException();
      }
      final previous = previousMatch(before, rule);
      if (previous != null &&
          previous.ruleAction == rule.ruleAction &&
          previous.content?.toLowerCase() == rule.content &&
          !previous.customExit &&
          previous.ruleTarget == rule.ruleTarget) {
        continue;
      }
      needed.add(rule);
    }
    final added = <Rule>[];
    for (final rule in desired) {
      if (!needed.contains(rule) &&
          !needed.any((other) => _covers(other, rule))) {
        continue;
      }
      final parent = added.indexWhere((other) => _covers(other, rule));
      added.insert(parent == -1 ? added.length : parent, rule);
    }
    final orders = indexing.generateNKeysBetween(
      null,
      before.firstOrNull?.order,
      added.length,
    );
    return RuleBatch._(profileId, List.unmodifiable(before), [
      for (final (i, rule) in added.indexed)
        rule.copyWith(profileId: profileId, order: orders[i]),
    ]);
  }

  Future<bool> commit(Database db, {required bool Function() current}) =>
      db.transaction(() async {
        final existing = await db.rulesDao.queryProfileRules(profileId).get();
        if (!current() || !ruleListEquality.equals(existing, before)) {
          return false;
        }
        for (final rule in additions) {
          await db.into(db.rules).insert(rule.toCompanion(profileId));
        }
        if (!current()) throw StateError('Profile changed');
        return true;
      });

  Future<bool> undo(Database db, {required bool Function() current}) =>
      db.transaction(() async {
        final existing = await db.rulesDao.queryProfileRules(profileId).get();
        final byId = {for (final rule in existing) rule.id: rule};
        if (!current() || additions.any((rule) => byId[rule.id] != rule)) {
          return false;
        }
        await db.rulesDao.delRules(additions.map((rule) => rule.id));
        if (!current()) throw StateError('Profile changed');
        return true;
      });
}
