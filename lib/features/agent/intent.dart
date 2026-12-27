import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';

const agentSites = {
  'anthropic',
  'apple',
  'baidu',
  'bilibili',
  'cursor',
  'deepseek',
  'discord',
  'disney',
  'doubao',
  'douyin',
  'facebook',
  'github',
  'google',
  'google-gemini',
  'hbo',
  'hulu',
  'instagram',
  'kuaishou',
  'line',
  'meta-ai',
  'microsoft',
  'netflix',
  'notion',
  'openai',
  'perplexity',
  'pornhub',
  'reddit',
  'signal',
  'slack',
  'spotify',
  'steam',
  'telegram',
  'tiktok',
  'twitch',
  'whatsapp',
  'x',
  'xai',
  'xiaohongshu',
  'youtube',
  'zhihu',
};

const _aliases = {
  '抖音': 'douyin',
  '抖音国际版': 'tiktok',
  '国际版抖音': 'tiktok',
  '抖音國際版': 'tiktok',
  '国际抖音': 'tiktok',
  '油管': 'youtube',
  '哔哩哔哩': 'bilibili',
  'b站': 'bilibili',
  '小红书': 'xiaohongshu',
  '小紅書': 'xiaohongshu',
  '快手': 'kuaishou',
  '知乎': 'zhihu',
  '豆包': 'doubao',
  '百度': 'baidu',
  '谷歌': 'google',
  '微软': 'microsoft',
  '奈飞': 'netflix',
  '奈飛': 'netflix',
  '网飞': 'netflix',
  '網飛': 'netflix',
  '电报': 'telegram',
  '飛機': 'telegram',
  '推特': 'x',
  'twitter': 'x',
  'chatgpt': 'openai',
  'claude': 'anthropic',
  'claude code': 'anthropic',
  'gemini': 'google-gemini',
  'meta ai': 'meta-ai',
  'grok': 'xai',
  'disney+': 'disney',
  'disney plus': 'disney',
  'tik tok': 'tiktok',
};

const _domains = {
  'muse': 'muse.ai',
  'meta muse': 'muse.ai',
  'muse ai': 'muse.ai',
};

final _domain = RegExp(
  r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$',
);
final _separator = RegExp(r'[,，;；。\n\r\\]+');
final _prefix = RegExp(r'^(?:请|請)?(?:帮我|幫我|给我|給我|我想)?\s*(?:把|让|讓|将|將)?\s*');
final _route = RegExp(
  r'^(.+?)\s*(?:走|通过|通過|使用|切换到|切換到|切到|设置为|設為|设为|改成|改用|用|→|->|\s+via\s+|\s+to\s+)\s*(.+)$',
  caseSensitive: false,
);
final _direct = RegExp(r'^(.+?)\s*(?:直连|直連|\s+direct)$', caseSensitive: false);
final _join = RegExp(r'\s*(?:、|和|与|與|及|\s+and\s+)\s*', caseSensitive: false);
final _negative = RegExp(
  r'不要|不用|别走|別走|不走|不想|禁止|排除|除了|除外|取消|删除|刪除|不再|(?:^|\s)(?:never|not|except|remove|avoid)\b',
  caseSensitive: false,
);
final _unsafe = RegExp(r'[,\x00-\x1f\x7f\u202a-\u202e\u2066-\u2069]');

Iterable<String> _clauses(String text) sync* {
  for (final part in text.split(_separator)) {
    final subjects = <String>[];
    for (final item in part.split('、')) {
      final line = item.trim().replaceFirst(_prefix, '');
      if (line.isEmpty) continue;
      subjects.add(line);
      if (_direct.hasMatch(line) || _route.hasMatch(line)) {
        yield subjects.join('、');
        subjects.clear();
      }
    }
    if (subjects.isNotEmpty) throw const FormatException();
  }
}

bool safeOutbound(String name) =>
    name.isNotEmpty &&
    name == name.trim() &&
    name.toUpperCase() != tailscaleOutbound &&
    !_unsafe.hasMatch(name) &&
    (name == 'DIRECT' ||
        !RuleTarget.builtinTargets.contains(name.toUpperCase()));

class RouteIntent {
  const RouteIntent(this.service, this.destination);

  final String service;
  final String destination;

  static List<RouteIntent> parse(String text) {
    if (text.length > 2048 || text.contains('://')) {
      throw const FormatException();
    }
    final rows = <RouteIntent>[];
    for (final line in _clauses(text)) {
      final via = _route.firstMatch(line);
      final match = via ?? _direct.firstMatch(line);
      if (match == null || _negative.hasMatch(line)) {
        throw const FormatException();
      }
      final raw = via?[2]!.trim() ?? 'DIRECT';
      final destination =
          const {'直连', '直連', 'direct'}.contains(raw.toLowerCase())
          ? 'DIRECT'
          : raw;
      if (!safeOutbound(destination) || _route.hasMatch(destination)) {
        throw const FormatException();
      }
      for (final value in match[1]!.split(_join)) {
        final service = value.trim();
        if (service.isEmpty || _unsafe.hasMatch(service) || rows.length >= 20) {
          throw const FormatException();
        }
        rows.add(RouteIntent(service, destination));
      }
    }
    if (rows.isEmpty) throw const FormatException();
    return rows;
  }

  String? get site {
    final key = service.toLowerCase();
    return agentSites.contains(key) ? key : _aliases[key];
  }

  String get domain {
    final key = service.toLowerCase();
    return _domains[key] ?? (validDomain(key) ? key : '');
  }

  static bool validDomain(String name) =>
      name.length <= 253 && _domain.hasMatch(name.toLowerCase());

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
