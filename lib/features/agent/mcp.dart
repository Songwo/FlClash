import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'mcp_session.dart';
import 'tools.dart';

const _bodyLimit = 16 * 1024;

class AgentMcp {
  AgentMcp._(this._server, AgentStatus Function() status, this._changed) {
    final random = Random.secure();
    token = base64Url.encode(List.generate(32, (_) => random.nextInt(256)));
    endpoint = Uri(
      scheme: 'http',
      host: '127.0.0.1',
      port: _server.port,
      path: '/mcp',
    );
    _session = McpSession(status, _changed);
    _server.idleTimeout = const Duration(seconds: 10);
    _server.listen(_serve, onError: (Object _) => _expire());
    _timer = Timer(const Duration(minutes: 10), _expire);
  }

  static Future<AgentMcp> start({
    required AgentStatus Function() status,
    required void Function() changed,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return AgentMcp._(server, status, changed);
  }

  final HttpServer _server;
  final void Function() _changed;
  late final Timer _timer;
  late final String token;
  late final Uri endpoint;
  McpSession? _session;
  int _inFlight = 0;

  bool get closed => _session == null;
  ({int profile, String text})? get draft => _session?.draft;

  void discard() => _session?.discard();

  Future<void> close() async {
    if (closed) return;
    _session = null;
    _timer.cancel();
    await _server.close(force: true);
  }

  void _expire() {
    if (closed) return;
    unawaited(close());
    _changed();
  }

  int? _reject(HttpRequest req) {
    final h = req.headers;
    if (h.value('host') != endpoint.authority || h['origin'] != null) {
      return HttpStatus.forbidden;
    }
    if (req.uri.toString() != '/mcp') return HttpStatus.notFound;
    if (h.value('authorization') != 'Bearer $token') {
      return HttpStatus.unauthorized;
    }
    if (req.method != 'POST') return HttpStatus.methodNotAllowed;
    if (h.contentType?.mimeType != 'application/json' ||
        h['content-encoding'] != null) {
      return HttpStatus.unsupportedMediaType;
    }
    final version = h.value('mcp-protocol-version');
    if (version != null && !McpSession.versions.contains(version)) {
      return HttpStatus.badRequest;
    }
    if (req.contentLength > _bodyLimit) return HttpStatus.requestEntityTooLarge;
    if (_inFlight > 4) return HttpStatus.tooManyRequests;
    return null;
  }

  Future<void> _serve(HttpRequest req) async {
    final reply = req.response;
    _inFlight++;
    try {
      reply.headers.set('Cache-Control', 'no-store');
      if (_reject(req) case final status?) {
        reply.statusCode = status;
        if (status == 405) reply.headers.set('Allow', 'POST');
        reply.persistentConnection = false;
        return;
      }
      final raw = await _read(req).timeout(const Duration(seconds: 5));
      if (closed) return;
      final result = _session!.dispatch(raw);
      if (result == null) {
        reply.statusCode = HttpStatus.accepted;
        return;
      }
      reply.headers.contentType = ContentType.json;
      reply.add(utf8.encode(jsonEncode(result)));
    } on FormatException {
      reply.statusCode = HttpStatus.badRequest;
      reply.headers.contentType = ContentType.json;
      reply.add(
        utf8.encode(jsonEncode(McpSession.error(null, -32700, 'Parse error'))),
      );
    } on TimeoutException {
      reply.statusCode = HttpStatus.requestTimeout;
      reply.persistentConnection = false;
    } catch (_) {
      reply.statusCode = HttpStatus.badRequest;
      reply.persistentConnection = false;
    } finally {
      _inFlight--;
      reply.close().ignore();
    }
  }

  Future<Object?> _read(HttpRequest req) async {
    final bytes = <int>[];
    await for (final chunk in req) {
      if (bytes.length + chunk.length > _bodyLimit) {
        throw const FormatException();
      }
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes));
  }
}
