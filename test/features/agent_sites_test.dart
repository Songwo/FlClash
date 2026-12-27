import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/features/agent/routing.dart';
import 'package:flutter_test/flutter_test.dart';

// GEOSITE.dat is a protobuf list of categories. Read only the category
// name and root or exact host entries needed by this offline fixture.
class _Fields {
  _Fields(this.bytes);

  final Uint8List bytes;
  int offset = 0;

  int number() {
    var value = 0;
    for (var shift = 0; shift < 35; shift += 7) {
      final byte = bytes[offset++];
      value |= (byte & 127) << shift;
      if (byte < 128) return value;
    }
    throw const FormatException();
  }

  Uint8List block() {
    final length = number();
    final start = offset;
    offset += length;
    return Uint8List.sublistView(bytes, start, offset);
  }

  Iterable<Uint8List> messages(int field) sync* {
    while (offset < bytes.length) {
      final tag = number();
      if (tag & 7 == 0) {
        number();
      } else if (tag & 7 == 2) {
        final data = block();
        if (tag >> 3 == field) yield data;
      } else {
        throw const FormatException();
      }
    }
  }
}

Map<String, _Fields> _categories() {
  final list = _Fields(File('assets/data/GEOSITE.dat').readAsBytesSync());
  final sites = <String, _Fields>{};
  for (final data in list.messages(1)) {
    final site = _Fields(data);
    final key = utf8.decode(site.messages(1).first).toLowerCase();
    if (agentSites.contains(key)) sites[key] = site;
  }
  return sites;
}

Set<String> _roots(_Fields site) {
  final roots = <String>{};
  for (final data in site.messages(2)) {
    final entry = _Fields(data);
    if (entry.number() == 8 && entry.number() == 2) {
      roots.add(utf8.decode(entry.messages(2).first));
    }
  }
  return roots;
}

void main() {
  test('all named categories exist in the bundled rules database', () {
    final categories = _categories();
    expect(categories.keys, unorderedEquals(agentSites));
    for (final entry in categories.entries) {
      expect(entry.value.messages(2), isNotEmpty, reason: entry.key);
    }
  });

  test(
    'the four-service example covers the expected roots without mixing them',
    () {
      final sites = _categories();
      final rows = RouteIntent.parse('抖音直连，TikTok 走英国，Muse 走美国，Pornhub 走日本');
      final domains = {
        for (final row in rows)
          row.destination: row.site == null
              ? {row.domain}
              : _roots(sites[row.site]!),
      };
      expect(
        domains['DIRECT'],
        containsAll(['douyin.com', 'douyincdn.com', 'douyinvod.com']),
      );
      expect(
        domains['英国'],
        containsAll(['tiktok.com', 'tiktokcdn.com', 'tiktokv.com']),
      );
      expect(domains['美国'], {'muse.ai'});
      expect(domains['日本'], containsAll(['pornhub.com', 'phncdn.com']));
      expect(_roots(sites['meta-ai']!), contains('muse.ai'));
      for (final entry in domains.entries) {
        for (final other in domains.entries) {
          if (entry.key == other.key) continue;
          for (final root in entry.value) {
            expect(
              other.value.any(
                (host) => host == root || host.endsWith('.$root'),
              ),
              isFalse,
              reason: root,
            );
          }
        }
      }
    },
  );
}
