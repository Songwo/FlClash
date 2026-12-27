import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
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
  ({RuleBatch batch, Mode mode})? _undo;
  int? _profileId;
  String? _notice;
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _reset() {
    _draft = [];
    _domains.clear();
    _picks.clear();
    _notice = null;
  }

  void _preview() {
    FocusScope.of(context).unfocus();
    setState(() {
      _reset();
      _profileId = ref.read(currentProfileProvider)?.id;
      try {
        _draft = RouteIntent.parse(_input.text);
      } on FormatException {
        _notice = context.appLocalizations.agentIncomplete;
      }
    });
  }

  Future<void> _choose(
    int index,
    List<String> groups,
    List<String> proxies,
    String? value,
  ) async {
    final l = context.appLocalizations;
    final draft = _draft;
    final target = await showNestedSheet<String>(
      context,
      builder: (sheet) => SelectionSheet<String>(
        title: l.ruleTarget,
        sections: [
          const SelectionSection(items: ['DIRECT']),
          SelectionSection(label: l.proxyGroup, items: groups),
          SelectionSection(label: l.proxies, items: proxies),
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

  Future<void> _apply(RuleBatch batch, Mode mode, {bool undo = false}) async {
    if (_busy) return;
    final l = context.appLocalizations;
    final setup = ref.read(setupActionProvider.notifier);
    final profile = ref.read(currentProfileProvider);
    final expected = undo ? Mode.rule : mode;
    bool current() =>
        mounted &&
        profile?.id == batch.profileId &&
        ref.read(currentProfileProvider) == profile &&
        ref.read(patchClashConfigProvider).mode == expected;
    if (!current()) {
      setState(() => _notice = l.agentStale);
      return;
    }
    setState(() {
      _busy = true;
      _notice = null;
    });
    var saved = false;
    try {
      if (!undo) {
        await setup.previewExtraRules(batch.profileId, batch.additions);
      }
      if (!current()) {
        if (mounted) _notice = l.agentStale;
        return;
      }
      saved = undo
          ? await batch.undo(database, current: current)
          : await batch.commit(database, current: current);
      if (!saved || !current()) {
        if (mounted) _notice = l.agentStale;
        return;
      }
      _undo = undo ? null : (batch: batch, mode: mode);
      _reset();
      ref.invalidate(setupStateProvider(batch.profileId));
      if (mode != Mode.rule) setup.changeMode(undo ? mode : Mode.rule);
      final ok = await setup.applyProfile();
      if (mounted) {
        _notice = ok ? (undo ? l.done : l.agentSaved) : l.agentReloadFailed;
      }
    } catch (_) {
      if (mounted) _notice = saved ? l.agentReloadFailed : l.agentCheckFailed;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final profile = ref.watch(currentProfileProvider);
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
              if (_draft.isEmpty || _profileId != profile?.id)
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
                  onPressed: () => _apply(last.batch, last.mode, undo: true),
                  child: Text(l.undo),
                ),
              if (_draft.isNotEmpty)
                if (profile == null || profile.id != _profileId)
                  ListFooter(
                    text: profile == null ? l.noProfileDirect : l.agentStale,
                    last: true,
                  )
                else
                  _review(profile, mode),
              generateSection(
                items: [
                  ListItem.open(
                    leading: const GlyphIcon(AppGlyphs.send),
                    title: Text(l.agentChat),
                    widget: const AgentView(),
                    onChanged: (value) {
                      if (!mounted || value is! String) return;
                      _input.text = value;
                      _preview();
                    },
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
    final List<String> groups;
    final List<String> proxies;
    if (profile.type == ProfileType.custom) {
      final data = ref.watch(proxyGroupsProvider(id));
      if (data.hasError) return ListFooter(text: l.agentCheckFailed);
      if (data.value == null) return ListFooter(text: l.loading);
      groups = data.requireValue
          .map((g) => g.name)
          .where(safeOutbound)
          .toList();
      final members = {for (final g in data.requireValue) ...?g.proxies};
      proxies = members
          .where(
            (name) =>
                safeOutbound(name) &&
                !groups.contains(name) &&
                !RuleTarget.ruleTargetNames.contains(name),
          )
          .toList();
    } else {
      final data = ref.watch(clashConfigProvider(id));
      if (data.hasError) return ListFooter(text: l.agentCheckFailed);
      if (data.value == null) return ListFooter(text: l.loading);
      groups = data.requireValue.proxyGroups
          .map((g) => g.name)
          .where(safeOutbound)
          .toList();
      proxies = data.requireValue.proxies
          .map((p) => p.name)
          .where(safeOutbound)
          .toList();
    }
    return _ruleEditor(id, mode, before, groups, proxies);
  }

  Widget _ruleEditor(
    int id,
    Mode mode,
    List<Rule> before,
    List<String> groups,
    List<String> proxies,
  ) {
    final l = context.appLocalizations;
    final available = {'DIRECT', ...groups, ...proxies};
    final items = <Widget>[];
    final desired = <Rule>[];
    for (final (index, intent) in _draft.indexed) {
      final domain = _domains[index] ?? intent.domain;
      final target = _picks[index] ?? intent.suggest(groups);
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
          title: Text('${intent.service} → ${intent.destination}'),
          subtitle: Text(
            [
              if (previous != null) previous.rawValue,
              if (rule != null && previous?.rawValue != rule.rawValue)
                '+ ${rule.rawValue}',
              if (!known) l.selectSplitStrategy,
              if (needsDomain) l.invalidHostContent,
            ].join('\n'),
          ),
          trailing: Text(known ? l.edit : l.select),
          onTap: () => _choose(index, groups, proxies, target),
        ),
      );
    }
    RuleBatch? batch;
    if (desired.length == _draft.length) {
      try {
        batch = RuleBatch.plan(id, before, desired);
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
            onPressed: _busy ? null : () => _apply(plan, mode),
            child: Text(l.applyNow),
          ),
        TextButton(onPressed: () => setState(_reset), child: Text(l.cancel)),
      ],
    );
  }
}
