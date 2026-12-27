import 'package:fl_clash/models/models.dart';

import 'intent.dart';

class _Region {
  _Region(String pattern)
    : label = RegExp(pattern, caseSensitive: false),
      request = RegExp(
        '^(?:$pattern)\\s*(?:节点|節點|线路|線路|组|組|代理)?\$',
        caseSensitive: false,
      );

  final RegExp label;
  final RegExp request;
}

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
      _Region(filter.regex.replaceFirst('(?i)', '')),
  _Region(r'🇩🇪|德国|德國|法兰克福|(?<![a-z])de(?![a-z])|germany|frankfurt'),
  _Region(r'🇨🇦|加拿大|多伦多|温哥华|(?<![a-z])ca(?![a-z])|canada|toronto|vancouver'),
  _Region(r'🇫🇷|法国|法國|巴黎|(?<![a-z])fr(?![a-z])|france|paris'),
  _Region(r'🇦🇺|澳大利亚|澳洲|悉尼|(?<![a-z])au(?![a-z])|australia|sydney'),
];

final _metadata = RegExp(
  r'剩余|剩餘|已用|流量|到期|过期|過期|套餐|官网|官網|网址|網址|公告|traffic|expir|remaining|reset|website',
  caseSensitive: false,
);
final _flag = RegExp(r'[\u{1F1E6}-\u{1F1FF}]{2}', unicode: true);

_Region? _regionOf(String name) {
  if (_metadata.hasMatch(name)) return null;
  final region = _regions.where((r) => r.label.hasMatch(name)).singleOrNull;
  if (region == null ||
      _flag.allMatches(name).any((m) => !region.label.hasMatch(m[0]!))) {
    return null;
  }
  return region;
}

class RouteTargets {
  RouteTargets(Iterable<String> groupNames, Iterable<String> nodeNames)
    : groups = groupNames.where(_allowed).toSet() {
    proxies = nodeNames
        .where(_allowed)
        .where((name) => !groups.contains(name))
        .toSet();
  }

  static bool _allowed(String name) => name != 'DIRECT' && safeOutbound(name);

  final Set<String> groups;
  late final Set<String> proxies;
  late final Set<String> available = {'DIRECT', ...groups, ...proxies};
  late final _groupRegions = {for (final g in groups) g: _regionOf(g)};
  late final _proxyRegions = {for (final p in proxies) p: _regionOf(p)};

  List<String> candidates(String destination) {
    final region = _regions
        .where((r) => r.request.hasMatch(destination))
        .singleOrNull;
    if (region == null) return const [];
    final matches = groups.where((g) => _groupRegions[g] == region).toList();
    if (matches.isNotEmpty) return matches;
    return proxies.where((p) => _proxyRegions[p] == region).toList();
  }

  String? suggest(String destination) {
    if (destination == 'DIRECT' || groups.contains(destination)) {
      return destination;
    }
    final matches = candidates(destination);
    if (matches.isNotEmpty) return matches.singleOrNull;
    return proxies.contains(destination) ? destination : null;
  }
}
