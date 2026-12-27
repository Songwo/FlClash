import 'package:fl_clash/common/network_guard.dart';
import 'package:fl_clash/common/recipe.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/core_compose.dart';

const _wg = NetworkLink(
  name: 'Team',
  description: 'WireGuard Tunnel',
  routes: ['10.0.0.0/8', '10.70.1.3/32', '224.0.0.0/4', 'ff00::/8'],
  dns: ['fec0:0:0:ffff::1', '10.0.0.53'],
  suffix: 'Dept.Example.',
);
const _wg2 = NetworkLink(
  name: 'Lab',
  description: 'WireGuard Tunnel #2',
  routes: ['10.1.2.0/24', 'fd12:34::/48', '203.0.113.17/32'],
  dns: ['192.0.2.53', 'fd12:34::53'],
);
const _lan = NetworkLink(
  name: 'Wi-Fi',
  kind: 71,
  description: 'Wi-Fi',
  routes: ['0.0.0.0/0', '::/0'],
);

NetworkGuard _inspect(List<NetworkLink> links) =>
    NetworkGuard.inspect(links, device: 'FlClash');

List<PatchEntry> _patch(NetworkGuard? guard, {String os = 'windows'}) =>
    recipePatchOf(
      PatchInputs(
        patchConfig: const PatchClashConfig(tun: Tun(enable: true)),
        appendSystemDns: false,
        guard: guard,
        os: os,
        defaultUA: 'Test',
      ),
    );

void main() {
  test(
    'two nested private tunnels keep public IPv6 separate and omit OS placeholders',
    () {
      final guard = _inspect([_wg, _wg2, _lan]);
      expect(guard.ready, isTrue);
      expect(guard.nested, isTrue);
      expect(guard.publicV6, isTrue);
      expect(
        guard.excluded,
        unorderedEquals([
          '10.0.0.0/8',
          '10.1.2.0/24',
          'fd12:34::/48',
          '203.0.113.17/32',
        ]),
      );
      expect(
        guard.servers,
        unorderedEquals(['10.0.0.53', '192.0.2.53', 'fd12:34::53']),
      );
      expect(guard.zones['dept.example'], ['10.0.0.53']);
      expect(_inspect([_lan, _wg2, _wg]), guard);
      expect(_inspect([_lan, _wg2, _wg]).hashCode, guard.hashCode);
    },
  );

  test(
    'a foreign default or split default blocks, the running app does not compete with itself',
    () {
      const external = NetworkLink(
        name: 'Other',
        description: 'sing-tun Tunnel',
        routes: ['0.0.0.0/0'],
      );
      const own = NetworkLink(
        name: 'FlClash',
        description: 'Tun',
        routes: ['0.0.0.0/0'],
      );
      expect(_inspect([_wg, external]).issue, GuardIssue.competing);
      expect(_inspect([_wg, own]).ready, isTrue);
      for (final route in ['::/0', '0.0.0.0/0', '128.0.0.0/1', '8000::/1']) {
        final wg = NetworkLink(
          name: 'Broad',
          description: 'WireGuard Tunnel',
          routes: [route],
        );
        expect(_inspect([wg]).issue, GuardIssue.fullTunnel);
      }
    },
  );

  test(
    'same network, conflicting split DNS, missing and malformed data fail closed',
    () {
      const duplicate = NetworkLink(
        name: 'Guest',
        description: 'WireGuard Tunnel',
        routes: ['10.0.0.0/8'],
      );
      const conflict = NetworkLink(
        name: 'Other',
        description: 'WireGuard Tunnel',
        routes: ['172.16.0.0/16'],
        suffix: 'dept.example',
        dns: ['172.16.0.1'],
      );
      const invalid = NetworkLink(
        name: 'Lab',
        description: 'WireGuard Tunnel',
        routes: ['bad/32'],
      );
      const empty = NetworkLink(
        name: 'Lab',
        description: 'WireGuard Tunnel',
        routes: ['ff00::/8'],
      );
      expect(_inspect([_wg, duplicate]).issue, GuardIssue.ambiguous);
      expect(_inspect([_wg, conflict]).issue, GuardIssue.ambiguous);
      expect(_inspect([_lan]).issue, GuardIssue.noTunnel);
      expect(_inspect([invalid]).issue, GuardIssue.unavailable);
      expect(_inspect([empty]).issue, GuardIssue.noRoutes);
    },
  );

  test('scoped to Windows, with a final disable if the survey failed', () {
    final guard = _inspect([_wg]);
    final other = _patch(guard, os: 'android');
    expect(
      other.map((v) => v.toJson()),
      _patch(null, os: 'android').map((v) => v.toJson()),
    );
    final last = _patch(const NetworkGuard.unavailable()).last;
    expect(last.path, ['tun', 'enable']);
    expect(last.value, false);
  });

  composedTest(
    'Concord retains existing exclusions, public policy and final rules after the guard',
    () async {
      final profile = await composedByCore({
        'tun': {
          'enable': true,
          'route-exclude-address': ['198.51.100.9/32'],
          'strict-route': true,
          'dns-hijack': ['any:53'],
        },
        'dns': {
          'enable': true,
          'nameserver': ['1.1.1.1'],
          'enhanced-mode': 'fake-ip',
          'nameserver-policy': {
            '+.example.org': ['1.0.0.1'],
            '+.dept.example': ['8.8.8.8'],
          },
        },
        'rules': ['DOMAIN-SUFFIX,example.org,REJECT', 'MATCH,DIRECT'],
      }, _patch(_inspect([_wg, _wg2])));
      final tun = profile['tun'] as Map;
      expect(tun['enable'], true);
      expect(tun['strict-route'], false);
      expect(tun['dns-hijack'], isEmpty);
      expect(
        tun['route-exclude-address'],
        containsAll([
          '10.0.0.0/8',
          '10.1.2.0/24',
          '203.0.113.17/32',
          '192.0.2.53/32',
          'fd12:34::53/128',
          '198.51.100.9/32',
        ]),
      );
      final dns = profile['dns'] as Map;
      expect(dns['enhanced-mode'], 'redir-host');
      expect(dns['nameserver-policy']['+.dept.example'], ['10.0.0.53']);
      expect(dns['nameserver-policy']['+.example.org'], ['1.0.0.1']);
      final rules = profile['rules'] as List;
      expect(rules, contains('IP-CIDR6,fd12:34::/48,DIRECT,no-resolve'));
      expect(rules, contains('DOMAIN-SUFFIX,dept.example,DIRECT'));
      expect(rules.sublist(rules.length - 2), [
        'DOMAIN-SUFFIX,example.org,REJECT',
        'MATCH,DIRECT',
      ]);
    },
  );

  composedTest(
    'a refusal wins over a profile that enables the virtual adapter',
    () async {
      final profile = await composedByCore({
        'tun': {'enable': true},
        'rules': ['MATCH,DIRECT'],
      }, _patch(_inspect([_lan])));
      expect(profile['tun']['enable'], false);
    },
  );
}
