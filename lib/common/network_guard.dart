import 'dart:io';

import 'package:collection/collection.dart';

enum GuardIssue {
  unavailable,
  noTunnel,
  noRoutes,
  fullTunnel,
  competing,
  ambiguous,
  missingResolver,
}

class NetworkLink {
  const NetworkLink({
    required this.name,
    required this.description,
    required this.routes,
    this.dns = const [],
    this.suffix = '',
    this.kind = 53,
  });

  final String name;
  final String description;
  final int kind;
  final List<String> routes;
  final List<String> dns;
  final String suffix;

  bool get wireGuard =>
      description.toLowerCase().startsWith('wireguard tunnel');

  bool get virtual =>
      const {23, 53, 131}.contains(kind) ||
      RegExp(
        r'wintun|wireguard|sing-tun|tap-windows|vpn|tailscale|clash|tun2socks',
        caseSensitive: false,
      ).hasMatch(description);
}

class _Range {
  _Range(this.address, this.length);

  final InternetAddress address;
  final int length;

  static _Range parse(String value) {
    final parts = value.split('/');
    if (parts.length != 2) throw const FormatException();
    final ip = InternetAddress(parts.first);
    final bits = int.parse(parts.last);
    if (bits < 0 || bits > ip.rawAddress.length * 8) {
      throw const FormatException();
    }
    return _Range(ip, bits);
  }

  bool get local =>
      address.isLoopback ||
      address.isLinkLocal ||
      address.isMulticast ||
      address.address == '255.255.255.255';

  bool contains(_Range other) {
    if (address.type != other.address.type || length > other.length) {
      return false;
    }
    final a = address.rawAddress;
    final b = other.address.rawAddress;
    for (var i = 0; i * 8 < length; i++) {
      final shift = (8 * (i + 1) - length).clamp(0, 7);
      if (a[i] >> shift != b[i] >> shift) return false;
    }
    return true;
  }

  String get cidr => '${address.address}/$length';
}

String? _domain(String value) {
  final suffix = value.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  if (suffix.isEmpty) return null;
  if (suffix.length > 253 ||
      !suffix
          .split('.')
          .every(
            (label) => RegExp(
              r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$',
            ).hasMatch(label),
          )) {
    throw const FormatException();
  }
  return suffix;
}

List<String> _validDns(Iterable<String> values) {
  final result = <String>{};
  for (final value in values) {
    final ip = InternetAddress(value);
    if (ip.address.startsWith('fec0:0:0:ffff:') ||
        ip.address == '0.0.0.0' ||
        ip.address == '::' ||
        ip.isMulticast) {
      continue;
    }
    result.add(ip.address);
  }
  return result.toList();
}

typedef TunnelExceptions = ({List<String> domains, List<String> hosts});

TunnelExceptions parseTunnelExceptions(String raw) {
  final domains = <String>{};
  final hosts = <String>{};
  for (final token in raw.split(RegExp(r'[,，\s]+'))) {
    if (token.isEmpty) continue;
    final ip = InternetAddress.tryParse(token);
    if (ip != null) {
      if (token.contains('%') ||
          ip.address == '::' ||
          ip.address == '0.0.0.0' ||
          _Range(ip, 0).local) {
        throw const FormatException();
      }
      hosts.add(ip.address);
    } else {
      final zone = _domain(token);
      if (zone == null ||
          !zone.contains('.') ||
          !RegExp(r'[a-z]').hasMatch(zone.split('.').last)) {
        throw const FormatException();
      }
      domains.add(zone);
    }
    if (domains.length + hosts.length > 32) throw const FormatException();
  }
  return (domains: domains.toList(), hosts: hosts.toList());
}

class NetworkGuard {
  const NetworkGuard._({
    this.issue,
    this.tunnels = const [],
    this.competitors = const [],
    this.excluded = const [],
    this.servers = const [],
    this.zones = const {},
    this.resolvers = const {},
    this.unscoped = const [],
    this.nested = false,
    this.publicV6 = false,
  });

  const NetworkGuard.unavailable() : this._(issue: GuardIssue.unavailable);

  final GuardIssue? issue;
  final List<String> tunnels;
  final List<String> competitors;
  final List<String> excluded;
  final List<String> servers;
  final Map<String, List<String>> zones;
  final Map<String, List<String>> resolvers;
  final List<String> unscoped;
  final bool nested;
  final bool publicV6;

  bool get ready => issue == null;

  NetworkGuard withExceptions(Map<String, String> saved) {
    if (saved.isEmpty) return this;
    final policy = {...zones};
    final paths = {...excluded};
    final missing = [...unscoped];
    var problem = issue;
    for (final MapEntry(:key, :value) in saved.entries) {
      final targets = resolvers[key];
      if (targets == null) {
        problem ??= GuardIssue.missingResolver;
        continue;
      }
      try {
        final extra = parseTunnelExceptions(value);
        for (final host in extra.hosts) {
          paths.add('$host/${host.contains(':') ? 128 : 32}');
        }
        if (targets.isEmpty && extra.domains.isNotEmpty) {
          problem ??= GuardIssue.missingResolver;
          continue;
        }
        for (final zone in extra.domains) {
          if (policy.containsKey(zone) &&
              !const ListEquality<String>().equals(policy[zone], targets)) {
            problem ??= GuardIssue.ambiguous;
            continue;
          }
          policy[zone] = targets;
          missing.remove(key);
        }
      } on FormatException {
        problem ??= GuardIssue.unavailable;
      }
    }
    return NetworkGuard._(
      issue: problem,
      tunnels: tunnels,
      competitors: competitors,
      excluded: List.unmodifiable(paths.toList()..sort()),
      servers: servers,
      zones: Map.unmodifiable(policy),
      resolvers: resolvers,
      unscoped: List.unmodifiable(missing),
      nested: nested,
      publicV6: publicV6,
    );
  }

  factory NetworkGuard.inspect(
    Iterable<NetworkLink> links, {
    required String device,
  }) {
    try {
      return _inspect(links, device);
    } on FormatException {
      return const NetworkGuard.unavailable();
    } on ArgumentError {
      return const NetworkGuard.unavailable();
    }
  }

  static NetworkGuard _inspect(Iterable<NetworkLink> links, String device) {
    final tunnels = <String>[];
    final competitors = <String>[];
    final excluded = <String>{};
    final servers = <String>{};
    final zones = <String, List<String>>{};
    final resolvers = <String, List<String>>{};
    final unscoped = <String>[];
    final seen = <(_Range, String)>[];
    var nested = false;
    var publicV6 = false;
    GuardIssue? issue;
    final ordered = links.sortedBy((link) => link.name);
    for (final link in ordered) {
      if (!link.wireGuard &&
          link.name.toLowerCase() == device.toLowerCase() &&
          link.kind == 53) {
        continue;
      }
      final ranges = link.routes
          .map(_Range.parse)
          .where((r) => !r.local)
          .toList();
      if (ranges.any((r) => r.length <= 1)) {
        if (link.wireGuard) {
          issue = GuardIssue.fullTunnel;
        } else if (link.virtual) {
          competitors.add(link.name);
          issue ??= GuardIssue.competing;
        } else {
          publicV6 |= ranges.any(
            (r) => r.length == 0 && r.address.type == InternetAddressType.IPv6,
          );
        }
      }
      if (!link.wireGuard) continue;
      tunnels.add(link.name);
      final candidates = ranges
          .where((r) => r.length > 1)
          .sortedBy<num>((r) => r.length);
      if (candidates.isEmpty) issue ??= GuardIssue.noRoutes;
      for (final range in candidates) {
        if (seen.any(
          (pair) => pair.$2 == link.name && pair.$1.contains(range),
        )) {
          continue;
        }
        for (final (prior, name) in seen) {
          if (name == link.name) continue;
          if (prior.contains(range) || range.contains(prior)) {
            if (prior.length == range.length) {
              issue ??= GuardIssue.ambiguous;
            } else {
              nested = true;
            }
          }
        }
        seen.add((range, link.name));
        excluded.add(range.cidr);
      }
      final dns = List<String>.unmodifiable(_validDns(link.dns));
      resolvers[link.name] = dns;
      servers.addAll(dns);
      final zone = _domain(link.suffix);
      if (zone != null) {
        if (zones.containsKey(zone) &&
            !const ListEquality<String>().equals(zones[zone], dns)) {
          issue ??= GuardIssue.ambiguous;
        }
        zones[zone] = dns;
      } else {
        unscoped.add(link.name);
      }
    }
    if (tunnels.isEmpty) issue ??= GuardIssue.noTunnel;
    return NetworkGuard._(
      issue: issue,
      tunnels: List.unmodifiable(tunnels),
      competitors: List.unmodifiable(competitors),
      excluded: List.unmodifiable(excluded.toList()..sort()),
      servers: List.unmodifiable(servers),
      zones: Map.unmodifiable(zones),
      resolvers: Map.unmodifiable(resolvers),
      unscoped: List.unmodifiable(unscoped),
      nested: nested,
      publicV6: publicV6,
    );
  }

  static const _eq = DeepCollectionEquality();

  @override
  bool operator ==(Object other) =>
      other is NetworkGuard &&
      issue == other.issue &&
      nested == other.nested &&
      publicV6 == other.publicV6 &&
      _eq.equals(tunnels, other.tunnels) &&
      _eq.equals(competitors, other.competitors) &&
      _eq.equals(excluded, other.excluded) &&
      _eq.equals(servers, other.servers) &&
      _eq.equals(resolvers, other.resolvers) &&
      _eq.equals(unscoped, other.unscoped) &&
      _eq.equals(zones, other.zones);

  @override
  int get hashCode => Object.hash(
    issue,
    nested,
    publicV6,
    _eq.hash(tunnels),
    _eq.hash(competitors),
    _eq.hash(excluded),
    _eq.hash(servers),
    _eq.hash(resolvers),
    _eq.hash(unscoped),
    _eq.hash(zones),
  );
}
