import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/agent/mcp.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent.dart';

class AgentMcpView extends ConsumerStatefulWidget {
  const AgentMcpView({super.key});

  @override
  ConsumerState<AgentMcpView> createState() => _AgentMcpViewState();
}

class _AgentMcpViewState extends ConsumerState<AgentMcpView> {
  AgentMcp? _server;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    unawaited(_server?.close());
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final active = _server;
      if (active != null) {
        _server = null;
        await active.close();
      } else {
        final server = await AgentMcp.start(
          status: () => readAgentStatus(ref),
          changed: _changed,
        );
        if (!mounted) {
          await server.close();
          return;
        }
        _server = server;
      }
    } catch (_) {
      if (mounted) _error = context.appLocalizations.agentMcpFailed;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      if (_server?.closed == true) {
        _server = null;
        _error = context.appLocalizations.timeout;
      }
    });
  }

  Future<void> _copy(String text) async {
    try {
      await dialogs.copy(text);
    } catch (_) {
      if (mounted) {
        setState(() => _error = context.appLocalizations.clipboardWriteFailed);
      }
    }
  }

  String _config(AgentMcp server) =>
      const JsonEncoder.withIndent('  ').convert({
        'mcpServers': {
          'flclash': {
            'type': 'http',
            'url': server.endpoint.toString(),
            'headers': {'Authorization': 'Bearer ${server.token}'},
          },
        },
      });

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final server = _server;
    final profileId = ref.watch(currentProfileProvider.select((p) => p?.id));
    return Scaffold(
      title: l.agentMcp,
      isLoading: _busy,
      body: SectionsView(
        children: [
          generateSection(
            footer: l.agentMcpHelp,
            last: true,
            items: [
              ListItem(
                title: Text(server == null ? l.disabled : l.running),
                trailing: Text(server == null ? l.start : l.close),
                onTap: _busy ? null : _toggle,
              ),
              if (server != null) ...[
                ListItem(
                  title: Text(l.address),
                  subtitle: Text(server.endpoint.toString()),
                  trailing: Text(l.copy),
                  onTap: () => _copy(server.endpoint.toString()),
                ),
                ListItem(
                  title: Text(l.token),
                  trailing: Text(l.copy),
                  onTap: () => _copy(server.token),
                ),
                ListItem(
                  title: Text(l.agentMcpCopy),
                  onTap: () => _copy(_config(server)),
                ),
              ],
            ],
          ),
          if (_error case final text?) ListFooter(text: text, last: true),
          if (server?.draft case final draft?)
            generateSection(
              title: l.agentRoutes,
              last: true,
              items: [
                ListItem(title: Text(draft.text)),
                if (draft.profile == profileId)
                  FilledButton(
                    onPressed: () {
                      if (server?.draft == draft) {
                        Navigator.of(context).pop(draft);
                      }
                    },
                    child: Text(l.preview),
                  )
                else
                  ListItem(title: Text(l.agentStale)),
                TextButton(onPressed: server?.discard, child: Text(l.cancel)),
              ],
            ),
        ],
      ),
    );
  }
}
