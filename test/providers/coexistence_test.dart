import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/network_guard.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/desktop/fakes.dart';
import '../helpers/app_paths.dart';
import '../helpers/core_mocks.dart';
import '../helpers/test_profiles.dart';

class _Setup extends SetupAction {
  final listeners = <bool>[];

  @override
  Future<void> setListening(bool running) async => listeners.add(running);

  @override
  Future<AuthorizeCode> authorizeCore() async => AuthorizeCode.none;

  @override
  void resetCoreTraffic() {}
}

const _office = NetworkLink(
  name: 'office',
  description: 'WireGuard Tunnel',
  routes: ['10.1.2.0/24'],
);
const _other = NetworkLink(
  name: 'other',
  description: 'sing-tun Tunnel',
  routes: ['0.0.0.0/0'],
);
const _state = SetupState(
  profileId: null,
  profileLastUpdateDate: null,
  profileType: ProfileType.file,
  rules: [],
  proxyGroups: [],
  addedRules: [],
  script: null,
  overrides: ProfileOverrides(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer host;
  late _Setup setup;
  late CoreMocks mocks;
  late NetworkGuard network;
  late List<Recipe> applied;
  Completer<void>? hold;
  late Completer<void> sent;
  setUpAll(() async {
    final dir = Directory.systemTemp.createTempSync('coexist-');
    addTearDown(() => dir.delete(recursive: true));
    await useAppPaths(dir);
    loadAppLocalizations(const Locale('en'));
    globalState.packageInfo = PackageInfo(
      appName: 'Test',
      packageName: 'test',
      version: '0.0.0',
      buildNumber: '0',
    );
    registerFallbackValue(const CoreOptionsArg(testUrl: ''));
    registerFallbackValue(const ComposeProfile(Recipe(source: '/')));
    registerFallbackValue(
      const HostSettings(
        externalController: '',
        secret: '',
        externalControllerCors: ControllerCorsArg(
          allowOrigins: [],
          allowPrivateNetwork: false,
        ),
        hostCredential: '',
      ),
    );
  });

  setUp(() {
    network = NetworkGuard.inspect([_office], device: 'FlClash');
    hold = null;
    sent = Completer<void>();
    applied = [];
    mocks = coreMocks();
    stubSilentFeeds(mocks.api);
    final session = DesktopCoreSession(
      sessionId: 'test',
      lease: FakeProcessLease(owner: CoreProcessOwner.helper, pid: 1),
      connectionGeneration: 1,
      launchEpoch: 1,
    );
    when(() => mocks.backend.session).thenReturn(session);
    when(() => mocks.api.lastWarnings()).thenAnswer((_) async => []);
    when(() => mocks.api.providers()).thenAnswer((_) async => []);
    when(
      () => mocks.api.applyConfig(
        profile: any(named: 'profile'),
        selection: any(named: 'selection'),
        options: any(named: 'options'),
        host: any(named: 'host'),
        tailscaleInbound: any(named: 'tailscaleInbound'),
        generation: any(named: 'generation'),
      ),
    ).thenAnswer((invocation) async {
      applied.add(
        (invocation.namedArguments[#profile] as ComposeProfile).recipe,
      );
      if (!sent.isCompleted) sent.complete();
      await hold?.future;
      return const ConfigApplyResult(digest: 'd');
    });
    host = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        currentProfileIdProvider.overrideWithBuild((_, _) => null),
        setupStateProvider.overrideWith((_, _) => _state),
        initProvider.overrideWithBuild((_, _) => true),
        isDeveloperBuildProvider.overrideWithValue(false),
        coreHandlerProvider.overrideWithValue(mocks.controller),
        setupActionProvider.overrideWith(_Setup.new),
        smartCoexistenceProvider.overrideWithValue(true),
        inspectNetworkProvider.overrideWithValue((_) async => network),
      ],
    );
    globalState.container = host;
    host.listen(updateParamsProvider, (_, _) {});
    host.listen(configInputsProvider, (_, _) {});
    host.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    setup = host.read(setupActionProvider.notifier) as _Setup;
    host.read(tunAuthorizationStateProvider.notifier).value = TunGrant(null);
    setup.setTun(true);
  });
  tearDown(() {
    globalState.appliedConfig = const AppliedUnknown();
    host.dispose();
  });

  test('a competing default never reaches apply or start', () async {
    network = NetworkGuard.inspect([_office, _other], device: 'FlClash');
    expect(await setup.setRunning(true), isFalse);
    expect(setup.listeners, isNot(contains(true)));
    expect(applied, isEmpty);
    expect(host.read(isStartProvider), isFalse);
  });
  test(
    'public IPv6 is enabled for this guarded session without changing the stored override',
    () async {
      final saved = host.read(patchClashConfigProvider);
      network = NetworkGuard.inspect([
        _office,
        const NetworkLink(
          name: 'Wi-Fi',
          kind: 71,
          description: 'Wireless',
          routes: ['0.0.0.0/0', '::/0'],
        ),
      ], device: 'FlClash');
      expect(await setup.setRunning(true), isTrue);
      expect(host.read(updateParamsProvider).ipv6, isTrue);
      expect(
        applied.single.patch.any(
          (p) =>
              p.path.length == 1 && p.path.first == 'ipv6' && p.value == true,
        ),
        isTrue,
      );
      expect(host.read(patchClashConfigProvider), saved);
      await setup.setRunning(false);
    },
  );

  test('a non-rule mode cannot silently take over public traffic', () async {
    setup.changeMode(Mode.direct);
    expect(await setup.setRunning(true), isFalse);
    expect(applied, isEmpty);
    expect(setup.listeners, isNot(contains(true)));
  });

  test('listeners wait for the guarded apply and a fresh survey', () async {
    hold = Completer<void>();
    final start = setup.setRunning(true);
    await Future.any([sent.future, start.then((_) {})]);
    expect(
      applied.single.patch.any(
        (p) =>
            p.path.last == 'route-exclude-address' &&
            (p.value as List).contains('10.1.2.0/24'),
      ),
      isTrue,
    );
    expect(setup.listeners, isEmpty);
    expect(host.read(updateParamsProvider).tun?.enable, isTrue);
    hold!.complete();
    final started = await start;
    final current = globalState.appliedConfig;
    expect(current, isA<AppliedRunning>());
    expect((current as AppliedRunning).built.inputs.$2.guard, network);
    expect(current.built.inputs.$2.patchConfig.tun.enable, isTrue);
    expect(host.read(updateParamsProvider).tun?.enable, isTrue);
    expect(started, isTrue);
    expect(setup.listeners, [true]);
    await setup.setRunning(false);
    expect(setup.listeners, [true, false]);
  });
  test(
    'a new route while applying cannot start an older configuration',
    () async {
      hold = Completer<void>();
      final start = setup.setRunning(true);
      await Future.any([sent.future, start.then((_) {})]);
      expect(sent.isCompleted, isTrue);
      network = NetworkGuard.inspect([_office, _other], device: 'FlClash');
      hold!.complete();
      expect(await start, isFalse);
      expect(setup.listeners, isNot(contains(true)));
      expect(host.read(isStartProvider), isFalse);
    },
  );
  test(
    'an interrupted handoff does not report a phantom protected start',
    () async {
      when(() => mocks.api.providers()).thenThrow(StateError('listing failed'));
      expect(await setup.setRunning(true), isFalse);
      expect(applied, hasLength(1));
      expect(setup.listeners, isNot(contains(true)));
      expect(host.read(isStartProvider), isFalse);
    },
  );
}
