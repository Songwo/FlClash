import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/agent/client.dart';
import 'package:fl_clash/features/agent/tools.dart';
import 'package:flutter_test/flutter_test.dart';

AgentStatus _status({int? id = 902831, Mode mode = Mode.rule}) => AgentStatus(
  profileId: id,
  mode: mode,
  core: CoreStatus.connected,
  started: true,
);

Map<String, Object> _response(String message) => {
  'choices': [
    {
      'message': {'content': message},
    },
  ],
};

void main() {
  test('only allowlisted status fields leave the client', () {
    expect(_status().summary(), {
      'hasProfile': true,
      'configuredMode': 'rule',
      'core': 'connected',
      'started': true,
    });
  });

  test('a proposal is inert until confirmed and returns a guarded undo', () {
    final changes = <Mode>[];
    final proposal = _status().propose(Mode.global)!;
    expect(_status(id: null).propose(Mode.global), isNull);
    expect(_status().propose(Mode.rule), isNull);
    expect(proposal.confirm(_status(id: 2), changes.add), isNull);
    expect(proposal.confirm(_status(mode: Mode.direct), changes.add), isNull);
    expect(changes, isEmpty);
    final undo = proposal.confirm(_status(), changes.add)!;
    expect(changes, [Mode.global]);
    expect(undo.confirm(_status(), changes.add), isNull);
    undo.confirm(_status(mode: Mode.global), changes.add);
    expect(changes, [Mode.global, Mode.rule]);
  });

  test('accepts secure and loopback Chat Completions endpoints', () {
    Uri? endpoint(String url) =>
        AgentSettings(baseUrl: url, model: 'model').endpoint;
    for (final host in [
      'https://example.org',
      'http://localhost:11434',
      'http://127.0.0.1:8080',
      'http://[::1]:8080',
    ]) {
      expect(endpoint('$host/v1/')?.toString(), '$host/v1/chat/completions');
      expect(
        endpoint('$host/v1/chat/completions')?.toString(),
        '$host/v1/chat/completions',
      );
    }
    for (final url in [
      'http://example.org',
      'http://localhost.example.org',
      'https://example.org?token=x',
      'https://user:pass@example.org',
      'file:///test',
      'https://example.org/#x',
      'https://example.org:70000',
      'https://',
      'https://example.org/bad path',
    ]) {
      expect(endpoint(url), isNull, reason: url);
    }
  });

  test('plain text is read only and JSON proposals are strictly validated', () {
    expect(AgentReply.parse(_response('use global')).mode, isNull);
    expect(
      AgentReply.parse(_response('{"answer":"ok","mode":null}')).mode,
      isNull,
    );
    for (final mode in Mode.values) {
      expect(
        AgentReply.parse(
          _response('{"answer":"ok","mode":"${mode.name}"}'),
        ).mode,
        mode,
      );
    }
    for (final invalid in [
      '',
      '{}',
      '{"mode":"direct"}',
      '{"answer":"bad","mode":"vpn"}',
      '{"answer":"bad","mode":"rule","cmd":"x"}',
      '{"answer":"","mode":"direct"}',
      'x' * 16001,
    ]) {
      expect(() => AgentReply.parse(_response(invalid)), throwsFormatException);
    }
  });

  test('model routing suggestions pass through the local parser first', () {
    final reply = AgentReply.parse(
      _response('{"answer":"review","routes":"TikTok → UK, Muse → US"}'),
    );
    expect(reply.routes, 'TikTok → UK, Muse → US');
    expect(reply.mode, isNull);
    expect(
      () => AgentReply.parse(
        _response('{"answer":"invalid","routes":"MATCH,DIRECT"}'),
      ),
      throwsFormatException,
    );
  });

  group('loopback transport', () {
    late HttpServer server;
    late AgentSettings settings;
    setUp(() async {
      final original = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = original);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      settings = AgentSettings(
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        model: 'test-model',
        key: 'test-only-key',
      );
    });
    tearDown(() async => server.close(force: true));

    Future<AgentReply> send(AgentRequest request) => request.send(
      settings: settings,
      status: _status(),
      history: [(question: 'earlier', answer: 'answer')],
      question: 'switch mode',
    );

    test(
      'sends only the explicit chat and summary, with separate authorization',
      () async {
        final handled = server.first.then((request) async {
          expect(request.method, 'POST');
          expect(request.uri.path, '/v1/chat/completions');
          expect(
            request.headers.value('authorization'),
            'Bearer test-only-key',
          );
          final body = await utf8.decoder.bind(request).join();
          expect(body, isNot(contains('test-only-key')));
          expect(body, isNot(contains('902831')));
          final payload = jsonDecode(body) as Map<String, dynamic>;
          expect(payload['model'], 'test-model');
          expect(payload['messages'], hasLength(4));
          request.response.write(
            jsonEncode(_response('{"answer":"preview","mode":"global"}')),
          );
          await request.response.close();
        });
        final reply = await send(AgentRequest());
        await handled;
        expect(reply.mode, Mode.global);
        expect(reply.text, 'preview');
      },
    );

    for (final code in [302, 401, 403, 500, 200]) {
      test(
        'handles HTTP $code without redirects or exposing the body',
        () async {
          var visits = 0;
          server.listen((request) async {
            visits++;
            await request.drain<void>();
            request.response.statusCode = code;
            if (code == 302) {
              request.response.headers.set('location', '/redirect');
            }
            request.response.write('private response');
            await request.response.close();
          });
          await expectLater(
            send(AgentRequest()),
            throwsA(switch (code) {
              401 || 403 => AgentFailure.access,
              200 => AgentFailure.response,
              _ => AgentFailure.network,
            }),
          );
          expect(visits, 1);
        },
      );
    }

    test('stopping a pending request closes the connection', () async {
      final request = AgentRequest();
      final pending = expectLater(send(request), throwsA(AgentFailure.network));
      await server.first;
      request.cancel();
      await pending;
    });
  });
}
