import 'package:fl_clash/common/recipe.dart';
import 'package:fl_clash/features/agent/routing.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/core_compose.dart';

const _names = ['UK', 'US', 'JP'];
const _existing = ['DOMAIN,existing.example,DIRECT', 'MATCH,DIRECT'];
const _expected = [
  'GEOSITE,douyin,DIRECT',
  'GEOSITE,tiktok,UK',
  'DOMAIN-SUFFIX,muse.ai,US',
  'GEOSITE,pornhub,JP',
];

List<Rule> _batch() {
  final outbounds = RouteTargets(_names, const []);
  final requests = RouteIntent.parse('抖音直连，TikTok 走英国，Muse 走美国，Pornhub 走日本');
  return RuleBatch.plan(17, [], [
    for (final item in requests)
      item.rule(
        item.domain,
        outbounds.suggest(item.destination)!,
        outbounds.available,
      ),
  ]).additions;
}

Map<String, Object?> _source(Iterable<String> groups) => {
  'proxy-groups': [
    for (final name in groups)
      {
        'name': name,
        'type': 'select',
        'proxies': ['DIRECT'],
      },
  ],
  'rules': _existing,
};

void main() {
  test(
    'Concord receives one ordered prepend patch for the complete request',
    () {
      final patch = recipePatchOf(
        PatchInputs(
          patchConfig: const PatchClashConfig(),
          appendSystemDns: false,
          addedRules: _batch(),
          defaultUA: 'FlClash-Test',
        ),
      );
      final entry = patch.singleWhere((item) => item.path.join('/') == 'rules');
      expect(entry.op, PatchOp.prepend);
      expect(entry.value, _expected);
    },
  );

  for (final platform in ['windows', 'android']) {
    composedTest(
      'the $platform profile retains the service rules above MATCH',
      () async {
        final output = await composedWithPatch(
          _source(_names),
          os: platform,
          addedRules: _batch(),
        );
        expect(output['rules'], [..._expected, ..._existing]);
      },
    );
  }

  composedTest(
    'removing a target before validation rejects the entire batch',
    () async {
      await expectLater(
        composedWithPatch(_source(['US', 'JP']), addedRules: _batch()),
        refusedWith('proxy [UK]'),
      );
    },
  );
}
