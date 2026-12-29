import 'dart:math' as math;

import 'package:fl_clash/models/models.dart';

/// A private, in-memory traffic log for previewing the flow board offline.
/// It never reads from or publishes events to the application's request log.
class FlowDemo {
  static const _paths = [
    ('Browser', 'ads.example', ['REJECT'], 'DomainSuffix', 0),
    ('Docs', 'docs.example', ['DIRECT'], 'Domain', 18),
    ('Studio', 'media.example', ['Tokyo 03', 'JP'], 'RuleSet', 82),
    ('Git', 'github.com', ['Seattle 01', 'US', 'Auto'], 'GeoSite', 128),
    ('Muse', 'muse.ai', ['New York 02', 'US'], 'DomainSuffix', 226),
    ('Douyin', 'douyin.com', ['DIRECT'], 'GeoSite', 362),
    ('TikTok', 'tiktok.com', ['London 01', 'UK'], 'GeoSite', 634),
  ];

  late ConnectionLog _log = ConnectionLog(16).open([
    for (final (i, path) in _paths.indexed)
      TrackerInfo(
        id: i + 1,
        start: DateTime.utc(2020).add(Duration(seconds: i)),
        metadata: Metadata(
          process: path.$1,
          host: path.$2,
          network: i == 5 ? 'udp' : 'tcp',
          sourceIP: '192.0.2.10',
          destinationIP: '198.51.100.${i + 1}',
        ),
        chains: path.$3,
        rule: path.$4,
        rulePayload: path.$2,
      ),
  ]);
  final _downloads = List<int>.filled(_paths.length, 0);
  final _uploads = List<int>.filled(_paths.length, 0);
  int _step = 0;

  ConnectionLog advance() {
    _step++;
    for (final (i, path) in _paths.indexed) {
      final speed = path.$5 * 1024;
      final phase = _step * .22 + i * 1.6;
      _downloads[i] += (speed * (.7 + .25 * math.sin(phase))).round();
      _uploads[i] += (speed * (.06 + .04 * math.cos(phase))).round();
    }
    return _log = _log.updateTraffic({
      for (var i = 0; i < _paths.length; i++)
        i + 1: (upload: _uploads[i], download: _downloads[i]),
    });
  }
}
