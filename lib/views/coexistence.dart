import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_guard.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class CoexistenceEntry extends StatelessWidget {
  const CoexistenceEntry({super.key});

  @override
  Widget build(BuildContext context) => ListItem.open(
    leading: const GlyphIcon(AppGlyphs.lock),
    title: Text(context.appLocalizations.guardTitle),
    widget: const CoexistenceView(),
  );
}

String _message(AppLocalizations l, GuardIssue? issue) => switch (issue) {
  GuardIssue.unavailable => l.guardUnavailable,
  GuardIssue.noTunnel => l.guardMissing,
  GuardIssue.noRoutes => l.guardNoRoutes,
  GuardIssue.fullTunnel => l.guardDefault,
  GuardIssue.competing => l.guardCompeting,
  GuardIssue.ambiguous => l.guardAmbiguous,
  null => l.guardReady,
};

class CoexistenceView extends ConsumerStatefulWidget {
  const CoexistenceView({super.key});

  @override
  ConsumerState<CoexistenceView> createState() => _CoexistenceViewState();
}

class _CoexistenceViewState extends ConsumerState<CoexistenceView> {
  var _busy = false;
  var _details = false;

  @override
  void initState() {
    super.initState();
    unawaited(_inspect());
  }

  Future<void> _inspect() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await ref.read(networkSurveyProvider.notifier).refresh();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final report = ref.watch(networkSurveyProvider);
    final active = ref.watch(isStartProvider);
    final enabled = ref.watch(smartCoexistenceProvider);
    final config = ref.watch(patchClashConfigProvider);
    final developer = ref.watch(isDeveloperBuildProvider);
    return Scaffold(
      title: l.guardTitle,
      isLoading: _busy,
      body: SectionsView(
        children: [
          generateSection(
            footer: active ? l.guardStopFirst : l.guardHelp,
            items: [
              ConfigToggleItem(
                enabled: !developer && !active && !_busy,
                title: (l) => l.guardTitle,
                selector: smartCoexistenceProvider,
                onChanged: (ref, value) => ref
                    .read(setupActionProvider.notifier)
                    .setCoexistence(value),
              ),
              ListItem(
                title: Text(
                  _busy
                      ? l.loading
                      : _message(
                          l,
                          report == null
                              ? GuardIssue.unavailable
                              : report.issue,
                        ),
                ),
                trailing: Text(l.guardScan),
                onTap: _busy ? null : _inspect,
              ),
              if (enabled && (!config.tun.enable || config.mode != Mode.rule))
                ListItem(title: Text(l.guardRefused)),
            ],
          ),
          if (report != null) ...[
            generateSection(
              title: l.guardProtected,
              items: [
                ListItem(
                  title: const Text('WireGuard'),
                  trailing: Text('${report.tunnels.length}'),
                  subtitle: _details ? Text(report.tunnels.join(' · ')) : null,
                ),
                ListItem(
                  title: Text(l.routeExcludeAddress),
                  trailing: Text('${report.excluded.length}'),
                  subtitle: _details ? Text(report.excluded.join('\n')) : null,
                ),
                ListItem(
                  title: const Text('DNS'),
                  trailing: Text('${report.servers.length}'),
                  subtitle: _details
                      ? Text(
                          [...report.servers, ...report.zones.keys].join('\n'),
                        )
                      : null,
                ),
                if (report.tunnels.isNotEmpty)
                  ListItem(
                    title: Text(_details ? l.showLess : l.showMore),
                    onTap: () => setState(() => _details = !_details),
                  ),
              ],
            ),
            if (report.nested) ListFooter(text: l.guardNested, last: true),
            if (report.publicV6) ListFooter(text: l.guardV6, last: true),
            if (report.zones.isEmpty && report.tunnels.isNotEmpty)
              ListFooter(text: l.guardDns, last: true),
          ],
          ListFooter(text: l.guardPrivacy, last: true),
        ],
      ),
    );
  }
}
