import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_guard.dart';
import 'package:fl_clash/manager/core_manager.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/core_mocks.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _RunningSetup extends SetupAction {
  final intents = <bool>[];

  @override
  bool get hasProtectedSession => true;

  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) async {
    intents.add(running);
    return true;
  }

  @override
  Future<void> updateConfigDebounce() async {}
  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {}
}

const _team = NetworkLink(
  name: 'Team',
  description: 'WireGuard Tunnel',
  routes: ['10.0.0.0/8'],
  dns: ['10.0.0.53'],
);
const _changed = NetworkLink(
  name: 'Team',
  description: 'WireGuard Tunnel',
  routes: ['10.0.0.0/8'],
  dns: ['10.0.0.54'],
);

void main() {
  for (final scenario in ['gone', 'dns', 'error', 'off']) {
    testWidgets(
      'a five-second recheck with $scenario never restarts a tunnel',
      (tester) async {
        loadAppLocalizations(const Locale('en'));
        final mocks = coreMocks();
        final owner = _RunningSetup();
        var scans = 0;
        final enabled = scenario != 'off';
        final host = ProviderContainer(
          overrides: [
            coreHandlerProvider.overrideWithValue(mocks.controller),
            profilesProvider.overrideWith(TestProfiles.new),
            currentProfileIdProvider.overrideWithBuild((_, _) => null),
            setupActionProvider.overrideWith(() => owner),
            isStartProvider.overrideWithValue(true),
            smartCoexistenceProvider.overrideWithValue(enabled),
            inspectNetworkProvider.overrideWithValue((device) async {
              scans++;
              if (scans <= 2)
                return NetworkGuard.inspect([_team], device: device);
              if (scenario == 'error') throw StateError('Read failed');
              return NetworkGuard.inspect([
                if (scenario == 'dns') _changed,
              ], device: device);
            }),
          ],
        );
        addTearDown(host.dispose);
        globalState.container = host;
        if (enabled) await host.read(networkSurveyProvider.notifier).refresh();
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: host,
            child: HostApp(
              navigatorKey: globalState.navigatorKey,
              builder: (context, child) {
                globalState.measure = Measure.of(context, 1);
                return BannerHost(stacked: false, topInset: 0, child: child!);
              },
              home: const CoreManager(child: SizedBox()),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 4999));
        expect(scans, enabled ? 1 : 0);
        await tester.pump(const Duration(milliseconds: 1));
        expect(scans, enabled ? 2 : 0);
        expect(owner.intents, isEmpty);
        await tester.pump(const Duration(seconds: 5));
        await tester.pump();
        expect(scans, enabled ? 3 : 0);
        expect(owner.intents, enabled ? [false] : isEmpty);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 10));
        expect(scans, enabled ? 3 : 0);
      },
      skip: !Platform.isWindows,
    );
  }
}
