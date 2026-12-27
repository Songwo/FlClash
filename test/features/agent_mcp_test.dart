import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/agent/mcp.dart';
import 'package:fl_clash/features/agent/mcp_session.dart';
import 'package:fl_clash/features/agent/tools.dart';
import 'package:flutter_test/flutter_test.dart';

const _sample = '抖音直连，TikTok 走英国\nMuse 走美国，Pornhub 走日本';
const _status = AgentStatus(
  profileId: 832459,
  mode: Mode.rule,
  core: CoreStatus.connected,
  started: true,
);
const _proposal = {
  'name': 'propose_routes',
  'arguments': {'routes': _sample},
};
typedef _Response = ({int code, dynamic body});

void main() {
  late AgentMcp server;
  late HttpClient client;
  var updates = 0;

  setUp(() async {
    final old = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = old);
    updates = 0;
    server = await AgentMcp.start(
      status: () => _status,
      changed: () => updates++,
    );
    client = HttpClient()..findProxy = (_) => 'DIRECT';
  });

  tearDown(() async {
    client.close(force: true);
    await server.close();
  });

  Future<_Response> send(
    String method, {
    Map<String, Object?> params = const {},
    bool notify = false,
    String? token,
    String? origin,
    String? host,
    String? version,
    String? body,
    String verb = 'POST',
    String path = '/mcp',
    String contentType = 'application/json',
  }) async {
    final req = await client.openUrl(verb, server.endpoint.resolve(path));
    req.headers
      ..set('Content-Type', contentType)
      ..set('Authorization', 'Bearer ${token ?? server.token}')
      ..set('Accept', 'application/json, text/event-stream');
    if (origin != null) req.headers.set('Origin', origin);
    if (host != null) req.headers.set('Host', host);
    if (version != null) req.headers.set('MCP-Protocol-Version', version);
    if (verb == 'POST') {
      final bytes = utf8.encode(
        body ??
            jsonEncode({
              'jsonrpc': '2.0',
              if (!notify) 'id': 1,
              'method': method,
              'params': params,
            }),
      );
      req.contentLength = bytes.length;
      req.add(bytes);
    }
    final res = await req.close();
    final text = await utf8.decoder.bind(res).join();
    return (code: res.statusCode, body: text.isEmpty ? null : jsonDecode(text));
  }

  test('negotiates MCP and reports only the allowlisted local state', () async {
    expect(server.endpoint.host, '127.0.0.1');
    final init = await send(
      'initialize',
      params: {'protocolVersion': '2025-06-18'},
    );
    expect(init.code, 200);
    expect(init.body['result']['protocolVersion'], '2025-06-18');
    expect((await send('notifications/initialized', notify: true)).code, 202);
    final tools = await send('tools/list');
    expect((tools.body['result']['tools'] as List).map((t) => t['name']), [
      'flclash_status',
      'preview_routes',
      'propose_routes',
    ]);
    final status = await send('tools/call', params: {'name': 'flclash_status'});
    expect(
      jsonDecode(status.body['result']['content'][0]['text'] as String),
      _status.summary(),
    );
    expect(status.body.toString(), isNot(contains('832459')));
    expect(status.body.toString(), isNot(contains(server.token)));
    expect(server.draft, isNull);
  });

  test(
    'dry run and local review are distinct and a waiting draft is protected',
    () async {
      final preview = await send(
        'tools/call',
        params: {..._proposal, 'name': 'preview_routes'},
      );
      final plan = jsonDecode(
        preview.body['result']['content'][0]['text'] as String,
      );
      expect(plan['routes'], hasLength(4));
      expect(plan['routes'][2]['domainSuffix'], 'muse.ai');
      expect(plan['applied'], isFalse);
      expect(updates, 0);
      expect(server.draft, isNull);
      final proposal = await send('tools/call', params: _proposal);
      expect(proposal.body['result']['isError'], isFalse);
      expect(server.draft, (profile: 832459, text: _sample));
      final again = await send(
        'tools/call',
        params: {
          ..._proposal,
          'arguments': {'routes': 'TikTok via JP'},
        },
      );
      expect(again.body['result']['isError'], isTrue);
      expect(server.draft?.text, _sample);
      expect(updates, 1);
      server.discard();
      expect(server.draft, isNull);
      expect(updates, 2);
      await server.close();
      expect(server.closed, isTrue);
      expect(server.draft, isNull);
    },
  );

  test(
    'rejects unauthorized, browser and unsupported transport requests',
    () async {
      expect((await send('ping', token: 'wrong')).code, 401);
      expect((await send('ping', origin: 'https://example.org')).code, 403);
      expect((await send('ping', host: 'example.org')).code, 403);
      expect((await send('ping', verb: 'GET')).code, 405);
      expect((await send('ping', version: 'other')).code, 400);
      expect((await send('ping', contentType: 'text/plain')).code, 415);
      expect((await send('ping', path: '/mcp?key=x')).code, 404);
      expect((await send('ping', body: 'x' * 17000)).code, 413);
      expect((await send('ping', body: '[')).code, 400);
      expect((await send('ping')).body['result'], isEmpty);
      expect(updates, 0);
    },
  );

  test(
    'no command, extra arguments or notification can change state',
    () async {
      for (final params in [
        {'name': 'apply_rules'},
        {
          ..._proposal,
          'arguments': {'routes': _sample, 'confirm': true},
        },
        {
          ..._proposal,
          'arguments': {'routes': 'MATCH,REJECT'},
        },
      ]) {
        final res = await send('tools/call', params: params);
        expect(
          res.body['error'] != null || res.body['result']['isError'] == true,
          isTrue,
        );
      }
      expect(
        (await send('tools/call', notify: true, params: _proposal)).code,
        202,
      );
      expect(server.draft, isNull);
      expect(updates, 0);
    },
  );

  test('a proposal requires a selected profile', () {
    final session = McpSession(
      () => const AgentStatus(
        profileId: null,
        mode: Mode.rule,
        core: CoreStatus.connected,
        started: false,
      ),
      () => fail('must not offer a draft'),
    );
    final response = session.dispatch({
      'jsonrpc': '2.0',
      'method': 'tools/call',
      'params': _proposal,
      'id': '123',
    });
    expect((response!['result'] as Map)['isError'], isTrue);
    expect(session.draft, isNull);
  });
}
