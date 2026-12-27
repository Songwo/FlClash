import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/enum/enum.dart';

import 'routing.dart';
import 'tools.dart';

class AgentSettings {
  const AgentSettings({
    required this.baseUrl,
    required this.model,
    this.key = '',
  });

  final String baseUrl;
  final String model;
  final String key;

  static bool _local(Uri uri) =>
      const {'127.0.0.1', 'localhost', '::1'}.contains(uri.host);

  Uri? get endpoint {
    final uri = Uri.tryParse(baseUrl);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'https' && !(uri.scheme == 'http' && _local(uri))) ||
        RegExp(r'[\s\\@]').hasMatch(baseUrl) ||
        uri.port < 1 ||
        uri.port > 65535 ||
        model.trim().isEmpty ||
        key.contains(RegExp(r'[^\x21-\x7e]'))) {
      return null;
    }
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    return uri.replace(
      path: path.endsWith('/chat/completions')
          ? path
          : '$path/chat/completions',
    );
  }
}

typedef AgentTurn = ({String question, String answer});

class AgentReply {
  const AgentReply(this.text, {this.mode, this.routes});

  final String text;
  final Mode? mode;
  final String? routes;

  static AgentReply parse(Object? response) {
    if (response case {
      'choices': [{'message': {'content': final String raw}}, ...],
    }) {
      final text = raw.trim();
      if (text.isEmpty || text.length > 16000) throw const FormatException();
      if (!text.startsWith('{')) return AgentReply(text);
      final data = jsonDecode(text);
      if (data case {
        'answer': final String answer,
        'routes': final String routes,
      } when data.length == 2 && answer.trim().isNotEmpty) {
        RouteIntent.parse(routes);
        return AgentReply(answer.trim(), routes: routes);
      }
      if (data case {
        'answer': final String answer,
        'mode': final mode,
      } when data.length == 2 && answer.trim().isNotEmpty) {
        if (mode == null) return AgentReply(answer.trim());
        for (final value in Mode.values) {
          if (mode == value.name) return AgentReply(answer.trim(), mode: value);
        }
      }
    }
    throw const FormatException();
  }
}

enum AgentFailure implements Exception { access, network, response, timeout }

class AgentRequest {
  final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..badCertificateCallback = (_, _, _) => false;

  void cancel() => _client.close(force: true);

  Future<AgentReply> send({
    required AgentSettings settings,
    required AgentStatus status,
    required Iterable<AgentTurn> history,
    required String question,
  }) async {
    try {
      final uri = settings.endpoint;
      if (uri == null) throw AgentFailure.network;
      if (AgentSettings._local(uri)) _client.findProxy = (_) => 'DIRECT';
      final payload = {
        'model': settings.model,
        'stream': false,
        'messages': [
          {
            'role': 'system',
            'content':
                'You are the FlClash assistant. Reply in the user language. '
                'Use plain JSON only: {"answer":"explanation","mode":null}. '
                'Only for an explicit request to change outbound mode, propose '
                'one mode: "rule", "global" or "direct". Explain consequences. '
                'For requests to route services, instead use exactly '
                '{"answer":"explanation","routes":"Douyin → DIRECT, TikTok → UK"}. '
                'Copy the requested service names or domains. Never guess a domain. '
                'Use one destination per service, no raw rules or commands. '
                'No profile means all traffic goes direct and no changes are available. '
                'You cannot apply changes, access logs or read credentials. '
                'Never request secrets. User confirmation is required. '
                'Latest local status: ${jsonEncode(status.summary())}',
          },
          for (final turn in history) ...[
            {'role': 'user', 'content': turn.question},
            {'role': 'assistant', 'content': turn.answer},
          ],
          {'role': 'user', 'content': question},
        ],
      };
      return await _post(
        uri,
        settings.key,
        payload,
      ).timeout(const Duration(seconds: 60));
    } on TimeoutException {
      throw AgentFailure.timeout;
    } on FormatException {
      throw AgentFailure.response;
    } on AgentFailure {
      rethrow;
    } catch (_) {
      throw AgentFailure.network;
    } finally {
      cancel();
    }
  }

  Future<AgentReply> _post(
    Uri uri,
    String key,
    Map<String, Object> payload,
  ) async {
    final request = await _client.postUrl(uri);
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    if (key.isNotEmpty) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    }
    request.add(utf8.encode(jsonEncode(payload)));
    final response = await request.close();
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw AgentFailure.access;
    }
    if (response.statusCode != 200) throw AgentFailure.network;
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 256 * 1024) throw AgentFailure.response;
      bytes.addAll(chunk);
    }
    return AgentReply.parse(jsonDecode(utf8.decode(bytes)));
  }
}
