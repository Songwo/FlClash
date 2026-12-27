import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/agent/apply.dart';
import 'package:fl_clash/features/agent/routing.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent.dart';
import 'agent_mcp.dart';
import 'coexistence.dart';
import 'connection/live_flows.dart';

class AgentHome extends ConsumerStatefulWidget {
  const AgentHome({super.key});

  @override
  ConsumerState<AgentHome> createState() => _AgentHomeState();
}

class _AgentHomeState extends ConsumerState<AgentHome> {
  final _input = TextEditingController();
  List<RouteIntent> _draft = [];
  final _domains = <int, String>{};
  final _picks = <int, String>{};
  RouteChange? _undo;
  Profile? _previewSource;
  Object? _source;
  RouteTargets? _targets;
  bool _details = false;
  String? _notice;
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _reset() {
    _draft = [];
    _details = false;
    _domains.clear();
    _picks.clear();
    _notice = null;
  }

  void _receive(Object? value) {
    if (!mounted || value is! ({int? profile, String text})) return;
    if (ref.read(currentProfileProvider)?.id != value.profile) {
      setState(() => _notice = context.appLocalizations.agentStale);
      return;
    }
    _input.text = value.text;
    _preview();
  }

  void _preview() {
    FocusScope.of(context).unfocus();
    setState(() {
      _reset();
      _previewSource = ref.read(currentProfileProvider);
      try {
        _draft = RouteIntent.parse(_input.text);
      } on FormatException {
        _notice = context.appLocalizations.agentIncomplete;
      }
    });
  }

  Future<void> _choose(int index, RouteTargets targets, String? value) async {
    final l = context.appLocalizations;
    final draft = _draft;
    final destination = draft[index].destination;
    final candidates = targets.candidates(destination).toSet();
    final target = await showNestedSheet<String>(
      context,
      builder: (sheet) => SelectionSheet<String>(
        title: l.ruleTarget,
        sections: [
          const SelectionSection(items: ['DIRECT']),
          if (candidates.isNotEmpty)
            SelectionSection(label: destination, items: candidates.toList()),
          SelectionSection(
            label: l.proxyGroup,
            items: targets.groups.difference(candidates).toList(),
          ),
          SelectionSection(
            label: l.proxies,
            items: targets.proxies.difference(candidates).toList(),
          ),
        ],
        labelBuilder: (name) => name,
        selectedOf: (_) => value,
        onSelected: (name) => Navigator.of(sheet).pop(name),
      ),
    );
    if (mounted && target != null && _draft == draft) {
      setState(() => _picks[index] = target);
    }
  }

  Future<void> _apply(RouteChange change, {bool undo = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    try {
      final result = await change.run(ref, undo: undo);
      if (!mounted) return;
      final l = context.appLocalizations;
      if (result == RouteResult.applied ||
          result == RouteResult.reverted ||
          result == RouteResult.reloadFailed) {
        _undo = undo ? null : change;
        _reset();
      }
      _notice = switch (result) {
        RouteResult.applied => l.agentSaved,
        RouteResult.reverted => l.done,
        RouteResult.stale => l.agentStale,
        RouteResult.rejected => l.agentCheckFailed,
        RouteResult.reloadFailed => l.agentReloadFailed,
        RouteResult.rolledBack => l.agentRolledBack,
        RouteResult.recoveryFailed => l.agentRecoveryFailed,
      };
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final profile = ref.watch(currentProfileProvider);
    final stale = !sameRouteSource(profile, _previewSource);
    final mode = ref.watch(
      patchClashConfigProvider.select((state) => state.mode),
    );
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        title: l.agentTitle,
        isLoading: _busy,
        body: IgnorePointer(
          ignoring: _busy,
          child: SectionsView(
            children: [
              generateSection(
                title: l.agentRoutes,
                footer: _draft.isEmpty ? l.agentRouteHelp : null,
                last: true,
                items: [
                  ListItem(
                    title: Text(profile?.realLabel ?? l.noProfileDirect),
                    trailing: Text(mode.label),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextField(
                      controller: _input,
                      enabled: !_busy,
                      keyboardType: TextInputType.multiline,
                      minLines: 3,
                      maxLines: null,
                      autocorrect: false,
                      enableIMEPersonalizedLearning: false,
                      inputFormatters: [LengthLimitingTextInputFormatter(2048)],
                      decoration: InputDecoration(
                        hintText: l.agentRouteExample,
                        hintMaxLines: 3,
                      ),
                      onChanged: (_) {
                        if (_draft.isNotEmpty || _notice != null) {
                          setState(_reset);
                        }
                      },
                    ),
                  ),
                  if (_draft.isEmpty)
                    ListItem(
                      leading: const GlyphIcon(AppGlyphs.sparkle),
                      title: Text(l.agentRouteExample),
                      onTap: () {
                        _input.text = l.agentRouteExample;
                        _preview();
                      },
                    ),
                ],
              ),
              if (_draft.isEmpty || stale)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Center(
                    child: FilledButton(
                      onPressed: _preview,
                      child: Text(l.preview),
                    ),
                  ),
                ),
              if (_notice case final text?) ListFooter(text: text, last: true),
              if (_undo case final last?
                  when profile?.id == last.batch.profileId)
                TextButton(
                  onPressed: () => _apply(last, undo: true),
                  child: Text(l.undo),
                ),
              if (_draft.isNotEmpty)
                if (profile == null || stale)
                  ListFooter(
                    text: profile == null ? l.noProfileDirect : l.agentStale,
                    last: true,
                  )
                else
                  _review(profile, mode),
              generateSection(
                items: [
                  if (system.isWindows) const CoexistenceEntry(),
                  const LiveFlowEntry(),
                  ListItem.open(
                    leading: const GlyphIcon(AppGlyphs.send),
                    title: Text(l.agentChat),
                    widget: const AgentView(),
                    onChanged: _receive,
                  ),
                  ListItem.open(
                    leading: const GlyphIcon(AppGlyphs.link),
                    title: Text(l.agentMcp),
                    widget: const AgentMcpView(),
                    onChanged: _receive,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _review(Profile profile, Mode mode) {
    final l = context.appLocalizations;
    final id = profile.id;
    final prior = ref.watch(profileRulesProvider(id));
    if (prior.hasError) return ListFooter(text: l.agentCheckFailed);
    final before = prior.value;
    if (before == null) return ListFooter(text: l.loading);
    if (profile.type == ProfileType.custom) {
      final data = ref.watch(proxyGroupsProvider(id));
      if (data.hasError) return ListFooter(text: l.agentCheckFailed);
      if (data.value == null) return ListFooter(text: l.loading);
      final groups = data.requireValue;
      if (!identical(_source, groups)) {
        _source = groups;
        _targets = RouteTargets(groups.map((g) => g.name), {
          for (final group in groups) ...?group.proxies,
        });
      }
    } else {
      final data = ref.watch(clashConfigProvider(id));
      if (data.hasError) return ListFooter(text: l.agentCheckFailed);
      if (data.value == null) return ListFooter(text: l.loading);
      final config = data.requireValue;
      if (!identical(_source, config)) {
        _source = config;
        _targets = RouteTargets(
          config.proxyGroups.map((g) => g.name),
          config.proxies.map((p) => p.name),
        );
      }
    }
    return _ruleEditor(profile, mode, before, _targets!);
  }

  Widget _ruleEditor(
    Profile profile,
    Mode mode,
    List<Rule> before,
    RouteTargets targets,
  ) {
    final l = context.appLocalizations;
    final available = targets.available;
    final items = <Widget>[];
    final desired = <Rule>[];
    for (final (index, intent) in _draft.indexed) {
      final domain = _domains[index] ?? intent.domain;
      final target = _picks[index] ?? targets.suggest(intent.destination);
      final known = available.contains(target);
      final needsDomain =
          intent.site == null && !RouteIntent.validDomain(domain);
      Rule? rule;
      if (known && !needsDomain) {
        rule = intent.rule(domain, target!, available);
        desired.add(rule);
      }
      final previous = rule == null ? null : previousMatch(before, rule);
      if (intent.site == null && intent.domain.isEmpty) {
        items.add(
          FormRow(
            key: ObjectKey(intent),
            title: intent.service,
            invalid: needsDomain,
            trailing: FormRowTextField(
              initialValue: domain,
              hintText: l.domain,
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableIMEPersonalizedLearning: false,
              onChanged: (value) =>
                  setState(() => _domains[index] = value.trim()),
            ),
          ),
        );
      }
      items.add(
        ListItem(
          title: Text(
            '${intent.service} → ${!known
                ? intent.destination
                : target == 'DIRECT'
                ? l.direct
                : target}',
          ),
          subtitle: Text(
            [
              if (rule != null && previous?.rawValue == rule.rawValue)
                l.agentNoChange
              else if (previous != null)
                '${previous.ruleTarget} → ${rule!.ruleTarget}',
              if (rule != null && !_details)
                intent.site == null
                    ? '${l.domain} · $domain'
                    : '${l.agentService} · ${intent.site}',
              if (_details && previous != null) previous.rawValue,
              if (_details &&
                  rule != null &&
                  previous?.rawValue != rule.rawValue)
                '+ ${rule.rawValue}',
              if (!known) l.selectSplitStrategy,
              if (needsDomain) l.invalidHostContent,
            ].join('\n'),
          ),
          trailing: Text(known ? l.edit : l.select),
          onTap: () => _choose(index, targets, target),
        ),
      );
    }
    RuleBatch? batch;
    if (desired.length == _draft.length) {
      try {
        batch = RuleBatch.plan(profile.id, before, desired);
      } on FormatException {
        batch = null;
      }
    }
    final plan = batch;
    return Column(
      children: [
        generateSection(
          title: l.preview,
          items: [
            ...items,
            if (desired.isNotEmpty)
              ListItem(
                title: Text(l.details(l.rules)),
                trailing: Text(_details ? l.showLess : l.showMore),
                onTap: () => setState(() => _details = !_details),
              ),
            if (mode != Mode.rule)
              ListItem(
                title: Text(l.outboundMode),
                trailing: Text('${mode.label} → ${l.rule}'),
              ),
          ],
          footer: l.agentReview,
          last: true,
        ),
        const SizedBox(height: 16),
        if (plan == null)
          ListFooter(text: l.agentIncomplete, last: true)
        else if (plan.additions.isEmpty && mode == Mode.rule)
          ListFooter(text: l.agentNoChange, last: true)
        else
          FilledButton(
            onPressed: _busy
                ? null
                : () => _apply(RouteChange(plan, profile, mode)),
            child: Text(l.applyNow),
          ),
        TextButton(onPressed: () => setState(_reset), child: Text(l.cancel)),
      ],
    );
  }
}
