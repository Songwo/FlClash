import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/agent/client.dart';
import 'package:fl_clash/features/agent/tools.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_settings.dart';

AgentStatus readAgentStatus(WidgetRef ref) => AgentStatus(
  profileId: ref.read(currentProfileProvider)?.id,
  mode: ref.read(patchClashConfigProvider).mode,
  core: ref.read(coreStatusProvider),
  started: ref.read(isStartProvider),
);

class AgentView extends ConsumerStatefulWidget {
  const AgentView({super.key});

  @override
  ConsumerState<AgentView> createState() => _AgentViewState();
}

class _AgentViewState extends ConsumerState<AgentView> {
  final _input = TextEditingController();
  late final ScrollController _scroll;
  final _history = <AgentTurn>[];
  AgentSettings? _settings;
  AgentRequest? _request;
  ModeProposal? _proposal;
  ({int? profile, String text})? _routes;
  bool _undo = false;
  bool _ready = false;
  String? _question;
  AgentFailure? _failure;

  @override
  void initState() {
    super.initState();
    _scroll = sheetScrollController(context);
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      if (await preferences.getAgentModel() case [final url, final model]) {
        final settings = AgentSettings(baseUrl: url, model: model);
        if (settings.endpoint != null) _settings = settings;
      }
    } catch (_) {
      _settings = null;
    } finally {
      if (mounted) setState(() => _ready = true);
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _configure() async {
    final result = await showFormSheet<AgentSettings>(
      context: context,
      builder: (_) => AgentSettingsForm(settings: _settings),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (_settings?.endpoint != result.endpoint ||
          _settings?.model != result.model ||
          _settings?.key != result.key) {
        _clear();
      }
      _settings = result;
    });
  }

  void _clear() {
    _history.clear();
    _routes = null;
    _failure = null;
    _proposal = null;
    _input.clear();
  }

  void _stop() {
    _request?.cancel();
    setState(() {
      _request = null;
      _input.text = _question ?? '';
      _question = null;
    });
  }

  Future<void> _send() async {
    final settings = _settings;
    final question = _input.text.trim();
    if (settings == null || _request != null || question.isEmpty) return;
    final status = readAgentStatus(ref);
    final request = AgentRequest();
    setState(() {
      _request = request;
      _question = question;
      _input.clear();
      _failure = null;
      _routes = null;
      _proposal = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    try {
      final reply = await request.send(
        settings: settings,
        status: status,
        history: _history.skip(_history.length > 4 ? _history.length - 4 : 0),
        question: question,
      );
      if (!mounted || _request != request) return;
      _history.add((question: question, answer: reply.text));
      if (_history.length > 20) _history.removeAt(0);
      if (reply.routes case final routes?) {
        _routes = (profile: status.profileId, text: routes);
      }
      if (reply.mode case final target?) {
        _proposal = status.propose(target);
        _undo = false;
      }
    } on AgentFailure catch (error) {
      if (!mounted || _request != request) return;
      _failure = error;
      _input.text = question;
    } finally {
      if (mounted && _request == request) {
        setState(() {
          _request = null;
          _question = null;
        });
      }
    }
  }

  void _confirm(ModeProposal proposal) {
    if (_proposal != proposal) return;
    final reverse = proposal.confirm(
      readAgentStatus(ref),
      (mode) => ref.read(setupActionProvider.notifier).changeMode(mode),
    );
    setState(() {
      _proposal = _undo ? null : reverse;
      _undo = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final busy = _request != null;
    return Scaffold(
      title: l.agentChat,
      isLoading: busy,
      iconActions: [
        if (_history.isNotEmpty && !busy)
          IconButtonData(
            glyph: AppGlyphs.delete,
            tooltip: l.clearAll,
            onPressed: () => setState(_clear),
          ),
        IconButtonData(
          glyph: AppGlyphs.settings,
          tooltip: l.agentSetup,
          onPressed: busy || !_ready ? null : _configure,
        ),
      ],
      body: Builder(builder: _body),
    );
  }

  Widget _body(BuildContext context) {
    final l = context.appLocalizations;
    final settings = _settings;
    final status = AgentStatus(
      profileId: ref.watch(currentProfileProvider.select((p) => p?.id)),
      mode: ref.watch(patchClashConfigProvider.select((p) => p.mode)),
      core: ref.watch(coreStatusProvider),
      started: ref.watch(isStartProvider),
    );
    final busy = _request != null;
    return Column(
      children: [
        Expanded(
          child: ListView(
            controller: _scroll,
            reverse: true,
            padding: context.listInsets.page(
              top: context.contentTopPadding,
              bottom: 12,
            ),
            children: [
              if (_routes case final routes?) _routePreview(l, status, routes),
              if (_proposal case final proposal?) _preview(l, status, proposal),
              if (_failure case final failure?)
                Text(switch (failure) {
                  AgentFailure.access => l.agentAccess,
                  AgentFailure.network => l.agentNetwork,
                  AgentFailure.response => l.agentResponse,
                  AgentFailure.timeout => l.agentTimeout,
                }, style: TextStyle(color: context.colorScheme.error)),
              if (_question case final question?)
                _message(l.agentYou, question),
              for (final turn in _history.reversed) ...[
                _message(l.agentTitle, turn.answer),
                _message(l.agentYou, turn.question),
              ],
              if (settings != null && _history.isEmpty && !busy)
                TextButton(
                  onPressed: () => _input.text = l.agentExample,
                  child: Text(l.agentExample),
                ),
              generateSection(
                title: l.status,
                footer: l.agentPrivacy,
                last: true,
                items: [
                  ListItem(
                    title: Text(l.outboundMode),
                    subtitle: status.profileId == null
                        ? Text(l.noProfileDirect)
                        : null,
                    trailing: Text(status.mode.label),
                  ),
                  ListItem(
                    title: Text(l.coreStatus),
                    trailing: Text(switch (status.core) {
                      CoreStatus.connected => l.connected,
                      CoreStatus.connecting => l.connecting,
                      CoreStatus.disconnected => l.disconnected,
                    }),
                  ),
                  ListItem(
                    title: Text(l.serviceStatus),
                    trailing: Text(status.started ? l.running : l.notRunning),
                  ),
                  ListItem(
                    leading: const GlyphIcon(AppGlyphs.sparkle),
                    title: Text(settings?.model ?? l.agentSetup),
                    subtitle: settings == null
                        ? null
                        : Text(settings.endpoint!.host),
                    onTap: busy || !_ready ? null : _configure,
                  ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: context.listInsets.page(bottom: context.bottomInset + 12),
          child: settings == null
              ? FilledButton(
                  onPressed: _ready ? _configure : null,
                  child: Text(_ready ? l.agentSetup : l.loading),
                )
              : Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _input,
                        enabled: !busy,
                        autocorrect: false,
                        enableIMEPersonalizedLearning: false,
                        decoration: InputDecoration(hintText: l.agentHint),
                        textInputAction: TextInputAction.send,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(2048),
                        ],
                        onSubmitted: (_) => _send(),
                      ),
                    ),
                    IconButton(
                      tooltip: busy ? l.stop : l.send,
                      onPressed: busy ? _stop : _send,
                      icon: GlyphIcon(busy ? AppGlyphs.close : AppGlyphs.send),
                    ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _routePreview(
    AppLocalizations l,
    AgentStatus status,
    ({int? profile, String text}) routes,
  ) {
    if (status.profileId != routes.profile) return Text(l.agentStale);
    return generateSection(
      title: l.agentRoutes,
      items: [
        ListItem(title: Text(routes.text)),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(routes),
          child: Text(l.preview),
        ),
      ],
    );
  }

  Widget _message(String who, String text) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          who,
          style: AppTextStyle.footnote
              .of(context, emphasized: true)
              .copyWith(color: context.colorScheme.primary),
        ),
        const SizedBox(height: 4),
        Text(text, style: AppTextStyle.body.of(context)),
      ],
    ),
  );

  Widget _preview(
    AppLocalizations l,
    AgentStatus status,
    ModeProposal proposal,
  ) {
    if (!proposal.validFor(status)) return Text(l.agentStale);
    return generateSection(
      title: l.outboundMode,
      items: [
        ListItem(title: Text('${proposal.from.label} → ${proposal.to.label}')),
        Wrap(
          alignment: WrapAlignment.end,
          children: [
            TextButton(
              onPressed: () => setState(() => _proposal = null),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: () => _confirm(proposal),
              child: Text(_undo ? l.undo : l.confirm),
            ),
          ],
        ),
      ],
    );
  }
}
