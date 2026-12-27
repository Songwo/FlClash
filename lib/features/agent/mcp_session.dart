import 'dart:convert';

import 'intent.dart';
import 'tools.dart';

const _schema = {
  'type': 'object',
  'properties': {
    'routes': {
      'type': 'string',
      'minLength': 1,
      'maxLength': 2048,
      'description':
          'Up to 20 comma-separated requests like Douyin direct, TikTok via UK, Muse via US. No YAML or URLs.',
    },
  },
  'required': ['routes'],
  'additionalProperties': false,
};
const _tools = [
  {
    'name': 'flclash_status',
    'description':
        'Get mode, core and service status, and whether a profile is selected. No configuration or identifiers.',
    'inputSchema': {
      'type': 'object',
      'properties': <String, Object>{},
      'additionalProperties': false,
    },
    'annotations': {'readOnlyHint': true},
  },
  {
    'name': 'preview_routes',
    'description':
        'Parse routing requests offline. The user reviews available targets in FlClash. Does not save or apply.',
    'inputSchema': _schema,
    'annotations': {'readOnlyHint': true},
  },
  {
    'name': 'propose_routes',
    'description':
        'Send one draft to the open FlClash review screen at the user’s request. Cannot apply changes or replace a waiting draft.',
    'inputSchema': _schema,
    'annotations': {'destructiveHint': false, 'openWorldHint': false},
  },
];

typedef _Json = Map<String, Object?>;

class McpSession {
  McpSession(this._status, this._changed);

  static const versions = ['2025-11-25', '2025-06-18', '2025-03-26'];
  final AgentStatus Function() _status;
  final void Function() _changed;
  ({int profile, String text})? _draft;
  ({int profile, String text})? get draft => _draft;

  void discard() {
    _draft = null;
    _changed();
  }

  static Map<String, Object?> error(Object? id, int code, String message) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message},
  };

  Map<String, Object?>? dispatch(Object? raw) {
    if (raw is! _Json || raw['jsonrpc'] != '2.0' || raw['method'] is! String) {
      return error(null, -32600, 'Invalid Request');
    }
    final method = raw['method'] as String;
    final id = raw['id'];
    if (!raw.containsKey('id')) return null;
    if (id is! String && id is! int) {
      return error(null, -32600, 'Invalid Request');
    }
    final params = raw['params'] ?? const <String, Object?>{};
    if (params is! _Json) return error(id, -32602, 'Invalid params');
    _Json ok(_Json result) => {'jsonrpc': '2.0', 'id': id, 'result': result};
    switch (method) {
      case 'initialize':
        final version = params['protocolVersion'];
        if (version is! String) return error(id, -32602, 'Invalid params');
        return ok({
          'protocolVersion': versions.contains(version)
              ? version
              : versions.first,
          'capabilities': {
            'tools': {'listChanged': false},
          },
          'serverInfo': {'name': 'flclash-routing', 'version': '1.0.0'},
        });
      case 'ping':
        return ok({});
      case 'tools/list':
        return ok({'tools': _tools});
      case 'tools/call':
        final args = params['arguments'] ?? const <String, Object?>{};
        if (args is! _Json) return error(id, -32602, 'Invalid params');
        final result = _call(params['name'], args);
        return result == null
            ? error(id, -32602, 'Unknown tool or invalid arguments')
            : ok(result);
      default:
        return error(id, -32601, 'Method not found');
    }
  }

  _Json? _call(Object? name, _Json args) {
    _Json content(Object value, {bool failed = false}) => {
      'content': [
        {'type': 'text', 'text': value is String ? value : jsonEncode(value)},
      ],
      'isError': failed,
    };
    if (name == 'flclash_status' && args.isEmpty) {
      return content(_status().summary());
    }
    if (name != 'preview_routes' && name != 'propose_routes') return null;
    final text = args['routes'];
    if (args.length != 1 || text is! String) return null;
    final List<RouteIntent> rows;
    try {
      rows = RouteIntent.parse(text);
    } on FormatException {
      return content('Invalid route instructions.', failed: true);
    }
    if (name == 'preview_routes') {
      return content({
        'applied': false,
        'routes': [
          for (final row in rows)
            {
              'service': row.service,
              'destination': row.destination,
              if (row.site != null) 'category': row.site,
              if (row.domain.isNotEmpty) 'domainSuffix': row.domain,
              'needsDomain': row.domain.isEmpty && row.site == null,
            },
        ],
      });
    }
    final id = _status().profileId;
    if (id == null || _draft != null) {
      return content(
        'Select a profile and clear any pending draft in FlClash first.',
        failed: true,
      );
    }
    _draft = (profile: id, text: text);
    _changed();
    return content({'applied': false, 'waitingForLocalReview': true});
  }
}
