import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/agent/apply.dart';
import 'package:fl_clash/features/agent/routing.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent.dart';
import 'agent_composer.dart';
import 'agent_mcp.dart';
import 'coexistence.dart';
import 'connection/live_flows.dart';
import 'profiles/profiles.dart';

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
    final compose = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AgentComposer(
          controller: _input,
          profile: profile?.realLabel ?? l.noProfileDirect,
          mode: mode.label,
          enabled: !_busy,
          onPreview: _draft.isEmpty || stale ? _preview : null,
          onChanged: () {
            if (_draft.isNotEmpty || _notice != null) setState(_reset);
          },
        ),
        if (_notice case final text?) ListFooter(text: text, last: true),
        if (_undo case final last? when profile?.id == last.batch.profileId)
          TextButton(
            onPressed: _busy ? null : () => _apply(last, undo: true),
            child: Text(l.undo),
          ),
      ],
    );
    final review = _reviewPane(profile, mode, stale);
    final tools = generateSection(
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
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1280),
                    child: LayoutBuilder(
                      builder: (context, box) {
                        const gap = 20.0;
                        final scale =
                            MediaQuery.textScalerOf(context).scale(16) / 16;
                        final wide = box.maxWidth >= 760 * scale.clamp(1, 1.5);
                        final width = wide
                            ? (box.maxWidth - gap) / 2
                            : box.maxWidth;
                        return Wrap(
                          spacing: gap,
                          runSpacing: 16,
                          children: [
                            SizedBox(
                              width: width,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  compose,
                                  if (wide) ...[
                                    const SizedBox(height: 16),
                                    tools,
                                  ],
                                ],
                              ),
                            ),
                            SizedBox(width: width, child: review),
                            if (!wide) SizedBox(width: width, child: tools),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _reviewPane(Profile? profile, Mode mode, bool stale) {
    if (_draft.isEmpty) return _draftMap();
    final l = context.appLocalizations;
    if (stale) return ListFooter(text: l.agentStale, last: true);
    if (profile != null) return _review(profile, mode);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AgentRouteMap(
          routes: _draft,
          title: l.preview,
          hint: l.agentProfileHint,
        ),
        const SizedBox(height: 16),
        generateSection(
          items: [
            ListItem.open(
              leading: const GlyphIcon(AppGlyphs.profiles),
              title: Text(l.profiles),
              widget: const ProfilesView(),
            ),
          ],
        ),
      ],
    );
  }

  Widget _draftMap() {
    final l = context.appLocalizations;
    final List<RouteIntent> sample;
    try {
      sample = RouteIntent.parse(l.agentRouteExample);
    } on FormatException {
      return ListFooter(text: l.agentRouteExample, last: true);
    }
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _input,
      builder: (context, value, child) {
        final empty = value.text.trim().isEmpty;
        if (!empty && value.composing.isCollapsed) {
          try {
            return AgentRouteMap(
              routes: RouteIntent.parse(value.text),
              title: l.agentRouteDraft,
              hint: l.agentDraftHint,
            );
          } on FormatException {
            // Keep the example visible while the next clause is incomplete.
          }
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AgentRouteMap(
              routes: sample,
              title: l.agentSample,
              hint: l.agentRouteExample,
            ),
            if (empty) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () {
                        _input.text = l.agentRouteExample;
                        _preview();
                      },
                child: Text(l.agentTryExample),
              ),
            ],
          ],
        );
      },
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
          leading: GlyphIcon(
            rule == null ? AppGlyphs.warning : AppGlyphs.checkCircle,
            size: 20,
            color: rule == null
                ? context.colorScheme.warning
                : context.colorScheme.success,
          ),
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
          trailing: Text(
            known ? l.edit : l.select,
            style: AppTextStyle.footnote
                .of(context, emphasized: true)
                .copyWith(color: context.colorScheme.primary),
          ),
          onTap: () => _choose(index, targets, target),
        ),
      );
    }
    return _reviewList(profile, mode, before, items, desired);
  }

  Widget _reviewList(
    Profile profile,
    Mode mode,
    List<Rule> before,
    List<Widget> items,
    List<Rule> desired,
  ) {
    final l = context.appLocalizations;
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
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
