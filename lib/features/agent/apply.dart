import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'routing.dart';

bool sameRouteSource(Profile? active, Profile? expected) {
  if (active == null || expected == null) return active == expected;
  return active == expected ||
      active ==
          expected.copyWith(
            currentGroupName: active.currentGroupName,
            unfoldSet: active.unfoldSet,
          );
}

enum RouteResult {
  applied,
  reverted,
  stale,
  rejected,
  reloadFailed,
  rolledBack,
  recoveryFailed,
}

class RouteChange {
  const RouteChange(this.batch, this.profile, this.mode);

  final RuleBatch batch;
  final Profile profile;
  final Mode mode;

  Future<RouteResult> run(WidgetRef ref, {bool undo = false}) async {
    final setup = ref.read(setupActionProvider.notifier);
    var expected = undo ? Mode.rule : mode;
    bool current() =>
        ref.context.mounted &&
        sameRouteSource(ref.read(currentProfileProvider), profile) &&
        ref.read(patchClashConfigProvider).mode == expected;

    Future<bool> reload(Mode to, {bool force = false}) async {
      try {
        ref.invalidate(setupStateProvider(batch.profileId));
        if (expected != to) {
          setup.changeMode(to);
          expected = to;
        }
        return current() &&
            await setup.applyProfile(silence: true, force: force) &&
            current() &&
            await setup.inputsApplied();
      } catch (_) {
        return false;
      }
    }

    if (profile.id != batch.profileId || !current()) return RouteResult.stale;
    try {
      if (!undo) {
        await setup.previewExtraRules(batch.profileId, batch.additions);
      }
      if (!current()) return RouteResult.stale;
      final saved = undo
          ? await batch.undo(database, current: current)
          : await batch.commit(database, current: current);
      if (!saved) return RouteResult.stale;
    } catch (_) {
      return current() ? RouteResult.rejected : RouteResult.stale;
    }
    if (!current()) return RouteResult.reloadFailed;
    if (await reload(undo ? mode : Mode.rule) && current()) {
      return undo ? RouteResult.reverted : RouteResult.applied;
    }
    if (undo || !current()) return RouteResult.reloadFailed;
    try {
      if (!await batch.undo(database, current: current)) {
        return RouteResult.reloadFailed;
      }
    } catch (_) {
      return RouteResult.reloadFailed;
    }
    return current() && await reload(mode, force: true) && current()
        ? RouteResult.rolledBack
        : RouteResult.recoveryFailed;
  }
}
