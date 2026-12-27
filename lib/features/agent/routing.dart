import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';

const _sites = {
  '抖音': 'douyin',
  'douyin': 'douyin',
  'tiktok': 'tiktok',
  'pornhub': 'pornhub',
  'youtube': 'youtube',
  'github': 'github',
  'netflix': 'netflix',
  'telegram': 'telegram',
  'google': 'google',
};

final _regions = [
  for (final filter in defaultFilters)
    if (const {
      'United States',
      'United Kingdom',
      'Japan',
      'Hong Kong',
      'Singapore',
      'South Korea',
      'Taiwan',
    }.contains(filter.label))
      RegExp(filter.regex.replaceFirst('(?i)', ''), caseSensitive: false),
];

final _domain = RegExp(
  r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
);
final _separator = RegExp(r'[,，、;；。\n\r\\]+');
final _route = RegExp(
  r'^(.+?)\s*(?:走|通过|使用|→|->|\s+via\s+|\s+to\s+)\s*(.+)$',
  caseSensitive: false,
);
final _direct = RegExp(r'^(.+?)\s*(?:直连|\s+direct)$', caseSensitive: false);

bool safeOutbound(String name) =>
    name.isNotEmpty &&
    name == name.trim() &&
    !RegExp(r'[,\x00-\x1f]').hasMatch(name);

class RouteIntent {
  const RouteIntent(this.service, this.destination);

  final String service;
  final String destination;

  static List<RouteIntent> parse(String text) {
    if (text.length > 2048) throw const FormatException();
    final rows = <RouteIntent>[];
    for (final part in text.split(_separator)) {
      final line = part.trim();
      if (line.isEmpty) continue;
      final via = _route.firstMatch(line);
      final match = via ?? _direct.firstMatch(line);
      if (match == null || rows.length >= 20) throw const FormatException();
      final service = match[1]!.trim();
      final destination = via?[2]!.trim() ?? 'DIRECT';
      if (service.isEmpty ||
          destination.isEmpty ||
          _route.hasMatch(destination) ||
          destination.contains('://')) {
        throw const FormatException();
      }
      rows.add(RouteIntent(service, destination));
    }
    if (rows.isEmpty) throw const FormatException();
    return rows;
  }

  String? get site => _sites[service.toLowerCase()];
  String get domain => validDomain(service) ? service.toLowerCase() : '';

  static bool validDomain(String name) =>
      name.length <= 253 && _domain.hasMatch(name.toLowerCase());

  String? suggest(Iterable<String> groups) {
    if (destination.toUpperCase() == 'DIRECT' || destination == '直连') {
      return 'DIRECT';
    }
    final available = groups.where(safeOutbound).toSet();
    if (available.contains(destination)) return destination;
    final region = _regions.where((r) => r.hasMatch(destination)).singleOrNull;
    if (region == null) return null;
    return available
        .where(
          (name) =>
              region.hasMatch(name) &&
              _regions.where((r) => r.hasMatch(name)).length == 1,
        )
        .singleOrNull;
  }

  Rule rule(String domain, String target, Set<String> available) {
    if (!safeOutbound(target) || !available.contains(target)) {
      throw const FormatException();
    }
    final suffix = domain.trim().toLowerCase();
    if (site == null && !validDomain(suffix)) throw const FormatException();
    return Rule(
      id: snowflake.id,
      ruleAction: site == null ? RuleAction.DOMAIN_SUFFIX : RuleAction.GEOSITE,
      content: site ?? suffix,
      ruleTarget: target,
    );
  }
}

Rule? previousMatch(List<Rule> rules, Rule proposed) => rules
    .where(
      (rule) =>
          rule.ruleAction == proposed.ruleAction &&
          rule.content?.toLowerCase() == proposed.content,
    )
    .firstOrNull;

class RuleBatch {
  const RuleBatch._(this.profileId, this.before, this.additions);

  final int profileId;
  final List<Rule> before;
  final List<Rule> additions;

  factory RuleBatch.plan(int profileId, List<Rule> before, List<Rule> desired) {
    final seen = <(RuleAction, String?)>{};
    final added = <Rule>[];
    for (final rule in desired) {
      if (!seen.add((rule.ruleAction, rule.content))) {
        throw const FormatException();
      }
      final previous = previousMatch(before, rule);
      if (previous != null &&
          !previous.customExit &&
          previous.ruleTarget == rule.ruleTarget) {
        continue;
      }
      added.add(rule);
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
