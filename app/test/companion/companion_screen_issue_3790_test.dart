import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/companion/companion_agent.dart';
import 'package:dsh_app/companion/companion_always_on.dart';
import 'package:dsh_app/companion/companion_float.dart';
import 'package:dsh_app/companion/companion_initiative.dart';
import 'package:dsh_app/companion/companion_initiative_owner.dart';
import 'package:dsh_app/companion/companion_local.dart';
import 'package:dsh_app/companion/companion_memory.dart';
import 'package:dsh_app/companion/companion_memory_worker.dart';
import 'package:dsh_app/companion/companion_pack.dart';
import 'package:dsh_app/companion/companion_residency.dart';
import 'package:dsh_app/companion/companion_screen_observer.dart';
import 'package:dsh_app/companion/companion_state.dart';
import 'package:dsh_app/companion/companion_voice.dart';
import 'package:dsh_app/companion/companion_voice_source.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/notify/chat_alerts.dart' show companionHostKey;
import 'package:dsh_app/pets/overlay_channel.dart';
import 'package:dsh_app/speech/speech_settings.dart';
import 'package:dsh_app/state/android_features.dart' show operatingSystemProvider;
import 'package:dsh_app/state/companion_agent_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/read_list_identity.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/companion/companion_page.dart' show companionScreenSilentMessage;
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

final _at = DateTime.utc(2026, 12, 17, 13, 0, 0).millisecondsSinceEpoch;

class _TestHost extends ActiveHostController {
  @override
  HostRef build() => HostRef.local;
}

class _MutableOverlay extends PetOverlayController {
  _MutableOverlay(this._initial);
  final PetOverlayStatus _initial;

  @override
  PetOverlayStatus build() => _initial;

  void emit(PetOverlayStatus next) => state = next;
}

class _Pack extends CompanionPackStore {
  _Pack(super.root);
  @override
  Future<({CompanionCharacter character, String? key})> characterIdentity() async =>
      (character: const CompanionCharacter(name: '伙伴'), key: 'issue-3790-character');
}

class _FakeMux implements DshMux {
  final _states = StreamController<DshConnectionState>.broadcast();
  DshConnectionState _state = DshConnectionState.connecting;
  final MuxGeneration _gen = const MuxGeneration(1, 'client-1', '/tmp');

  @override
  DshConnectionState get state => _state;

  @override
  Stream<DshConnectionState> get states => _states.stream;

  @override
  MuxGeneration get generation => _gen;

  void emit(DshConnectionState next) {
    _state = next;
    _states.add(next);
  }

  Future<void> dispose() => _states.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDshClient implements DshClient {
  _FakeDshClient(this._mux, this._listModels);

  final _FakeMux _mux;
  final Future<ModelCatalog> Function() _listModels;
  final _hostEvents = StreamController<HostEvent>.broadcast();

  @override
  DshMux get mux => _mux;

  @override
  Stream<HostEvent> get hostEvents => _hostEvents.stream;

  @override
  Future<ModelCatalog> listModels() => _listModels();

  Future<void> dispose() async {
    await _hostEvents.close();
    await _mux.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CatalogBox extends Notifier<ModelCatalog?> {
  @override
  ModelCatalog? build() => null;

  void set(ModelCatalog? next) => state = next;
}

class _ScopeBump extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state++;
}

class _EmptySettings extends SettingsController {
  @override
  AppSettings build() => const AppSettings();
}

final _catalogBoxProvider = NotifierProvider<_CatalogBox, ModelCatalog?>(_CatalogBox.new);
final _scopeBumpProvider = NotifierProvider<_ScopeBump, int>(_ScopeBump.new);

final _workbuddyCatalog = ModelCatalog(
  defaultSelection: const ModelSelection(provider: 'workbuddy', model: 'glm-5.3-flash'),
  routableProviders: const ['workbuddy'],
  groups: const [
    ProviderGroup(
      'workbuddy',
      'WorkBuddy',
      [ModelInfo(provider: 'workbuddy', id: 'glm-5.3-flash', name: 'GLM-5.3 Flash')],
    ),
  ],
  failures: const [],
);

http.Response _classifySseResponse() {
  final payload = jsonEncode({
    'scene': 'video',
    'mood': 'fun',
    'salience': 0.9,
    'busy': false,
    'emotion': 'happy',
    'quip': '这段弹幕好多',
    'saw': '视频画面',
  });
  final events = [
    {
      'type': 'message_start',
      'message': {
        'id': 'classify-1',
        'role': 'assistant',
        'content': [],
        'usage': {'input_tokens': 10, 'output_tokens': 0},
      },
    },
    {
      'type': 'content_block_start',
      'index': 0,
      'content_block': {'type': 'text', 'text': ''},
    },
    {
      'type': 'content_block_delta',
      'index': 0,
      'delta': {'type': 'text_delta', 'text': payload},
    },
    {'type': 'content_block_stop', 'index': 0},
    {
      'type': 'message_delta',
      'delta': {'stop_reason': 'end_turn'},
      'usage': {'input_tokens': 10, 'output_tokens': 20},
    },
    {'type': 'message_stop'},
  ];
  return http.Response.bytes(
    utf8.encode([for (final event in events) 'event: ${event['type']}\ndata: ${jsonEncode(event)}\n\n'].join()),
    200,
    headers: {'content-type': 'text/event-stream; charset=utf-8'},
  );
}

void _stubAuxiliaryChannels(TestDefaultBinaryMessenger messenger, {bool acceptCompanionLine = true}) {
  messenger.setMockMethodCallHandler(const MethodChannel('dsh/companion_voice'), (_) async => true);
  messenger.setMockMethodCallHandler(const MethodChannel('dsh/pet_overlay'), (call) async {
    if (call.method == 'status') return {'showing': true, 'interactive': true};
    if (call.method == 'companionLine') return acceptCompanionLine;
    return null;
  });
  messenger.setMockMethodCallHandler(const MethodChannel('dsh/companion_widget'), (_) async => true);
  messenger.setMockMethodCallHandler(const MethodChannel('dsh/companion_reminders'), (call) async {
    if (call.method == 'clock') return {'utcMs': _at, 'zoneId': 'Asia/Shanghai', 'offsetSeconds': 28800};
    if (call.method == 'capabilities') return {'executorId': 'issue-3790-phone'};
    return null;
  });
  messenger.setMockMethodCallHandler(const MethodChannel('dsh/companion'), (_) async => {
    'enabled': false,
    'granted': false,
    'unlocked': true,
    'levels': <String, String>{},
    'received': 0,
    'judged': 0,
    'said': 0,
    'epoch': 1,
    'consentEpoch': 1,
  });
  messenger.setMockMethodCallHandler(CompanionResidency.channel, (_) async => {
    'enabled': true,
    'running': true,
    'epoch': 1,
  });
}

void _clearAuxiliaryChannels(TestDefaultBinaryMessenger messenger) {
  for (final name in const [
    'dsh/companion_voice',
    'dsh/pet_overlay',
    'dsh/companion_widget',
    'dsh/companion_reminders',
    'dsh/companion',
    'dsh/phone',
    'dsh/companion_screen/state',
  ]) {
    messenger.setMockMethodCallHandler(MethodChannel(name), null);
  }
  messenger.setMockMethodCallHandler(CompanionResidency.channel, null);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('rebinds screen vision automatically when model catalog loads after engine restart', () async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevOverrides);
    const phone = MethodChannel('dsh/phone');
    const states = MethodChannel('dsh/companion_screen/state');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final root = await Directory.systemTemp.createTemp('issue-3790-rebind-');
    final memory = CompanionMemoryOwner(
      CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => _at),
      CompanionLocal.at(root, nowMilliseconds: () => _at),
      nowMilliseconds: () => _at,
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'v': 1,
        'kind': 'screen',
        'supported': true,
        'instanceId': 'inst-1',
        'provider': 'workbuddy',
        'model': 'glm-5.3-flash',
        'capability': {
          'noTools': true,
          'transientImage': 'jpeg-512-inline',
          'physicalDispatch': 'fetch-invoked',
          'rawUsage': 'deepseek-messages-cumulative',
          'maxPhysicalRequests': 1,
        },
      }));
      await req.response.close();
    });
    final dshClient = DshClient(DshConnection(Uri.parse('http://127.0.0.1:${server.port}')));
    final connection = HostConnection(client: dshClient, isLocal: true);
    var resident = false;
    var generation = 0;

    _stubAuxiliaryChannels(messenger);
    messenger.setMockMethodCallHandler(states, (_) async => null);
    messenger.setMockMethodCallHandler(phone, (call) async {
      final args = call.arguments as Map?;
      if (call.method == 'companionScreenState') {
        if (args?['op'] == 'resident') {
          resident = args?['active'] == true;
          generation++;
        }
        return {
          'enabled': true,
          'resident_active': resident,
          'generation': generation,
          'frequency': 'live',
          'vision_enabled': true,
          'image_capture_supported': true,
          'vision_host': companionHostKey(HostRef.local),
          'vision_selection': const {'provider': 'workbuddy', 'model': 'glm-5.3-flash'},
        };
      }
      if (call.method == 'companionScreenSample') {
        return {'status': 'unknown_application'};
      }
      return null;
    });

    final overlayCtrl = _MutableOverlay(const PetOverlayStatus(showing: true, interactive: true));
    final container = ProviderContainer(
      overrides: [
        operatingSystemProvider.overrideWithValue('android'),
        activeHostProvider.overrideWith(_TestHost.new),
        activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(connection)),
        readListLiveConnectionProvider.overrideWithValue(connection),
        companionFloatStoreProvider.overrideWithValue(() async => _Pack(root)),
        companionMemoryOwnerProvider(root.absolute.path).overrideWith((ref) => memory),
        companionSpeakerProvider.overrideWith((ref) {
          final voice = CompanionVoice(const MethodChannel('dsh/companion_voice'));
          final speaker = CompanionSpeaker(voice, () => MockClient((_) async => http.Response('', 200)), () async => root);
          ref.onDispose(() {
            speaker.dispose();
            voice.dispose();
          });
          return speaker;
        }),
        companionEffectiveVoiceProvider.overrideWithValue(
          const CompanionVoiceSettings(on: false, source: CompanionVoiceSource.system),
        ),
        petOverlayProvider.overrideWith(() => overlayCtrl),
        companionAgentProvider.overrideWith((ref) {
          final agent = CompanionAgent(
            ref: ref,
            memoryTransport: () => CompanionLightMemoryTransport(apiKey: () => ''),
            host: () => null,
            client: http.Client.new,
            apiKey: () => '',
          );
          ref.onDispose(agent.dispose);
          return agent;
        }),
        companionInitiativeClockProvider.overrideWithValue(
          () => CompanionInitiativeClock(wallMs: _at, monoMs: 0, offsetMinutes: 480),
        ),
        modelSelectionScopeProvider.overrideWith((ref) {
          ref.watch(_scopeBumpProvider);
          return Object();
        }),
        currentModelCatalogProvider.overrideWith((ref) => ref.watch(_catalogBoxProvider)),
      ],
    );
    addTearDown(() async {
      container.dispose();
      memory.dispose();
      await dshClient.close();
      await server.close(force: true);
      try {
        if (root.existsSync()) await root.delete(recursive: true);
      } on FileSystemException {
        // Windows can keep a brief handle on the temp directory during teardown.
      }
      _clearAuxiliaryChannels(messenger);
    });

    final ownerSub = container.listen(companionAlwaysOnOwnerProvider, (_, _) {});
    addTearDown(ownerSub.close);
    final owner = ownerSub.read();
    await container.read(companionResidencyProvider.notifier).refresh();
    await owner.submit('');
    await pumpEventQueue();
    expect(owner.active, isTrue);
    expect(owner.screen.state.value['resident_active'], true);

    // Engine restarts: scope changes while modelCatalogProvider is still loading (null).
    container.read(_scopeBumpProvider.notifier).bump();
    await pumpEventQueue();
    expect(owner.screen.state.value['vision_status'], 'unavailable');

    // Catalog finishes loading asynchronously (e.g. after healProviderKeys) without toggling the switch.
    container.read(_catalogBoxProvider.notifier).set(_workbuddyCatalog);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await pumpEventQueue();

    expect(
      owner.screen.state.value['vision_status'],
      'available',
      reason: 'vision status must automatically rebind once currentModelCatalogProvider finishes loading',
    );
  });

  test('modelCatalogProvider retries automatically when mux connects after initial listModels failure', () async {
    final mux = _FakeMux();
    var attempts = 0;
    final client = _FakeDshClient(mux, () async {
      attempts++;
      if (mux.state != DshConnectionState.connected) throw Exception('engine warming up');
      return _workbuddyCatalog;
    });
    final connection = HostConnection(client: client, isLocal: true);
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        activeHostProvider.overrideWith(_TestHost.new),
        readListLiveConnectionProvider.overrideWithValue(connection),
        readListIdentityProvider.overrideWithValue(const ReadListIdentity('local-test')),
        settingsProvider.overrideWith(_EmptySettings.new),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await client.dispose();
    });

    final sub = container.listen(modelCatalogProvider, (_, _) {});
    addTearDown(sub.close);

    // First load fails while mux is still connecting (no automatic retry when retries are exhausted).
    await expectLater(container.read(modelCatalogProvider.future), throwsA(isA<Exception>()));
    expect(attempts, 1);

    // Mux finishes connecting — catalog should automatically invalidate and reload.
    mux.emit(DshConnectionState.connected);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final catalog = await container.read(modelCatalogProvider.future);
    expect(catalog, isNotNull);
    expect(attempts, 2);
  });

  test('resumes screen watching when overlay transitions showing false -> true after in-app session interaction', () async {
    const phone = MethodChannel('dsh/phone');
    const states = MethodChannel('dsh/companion_screen/state');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final root = await Directory.systemTemp.createTemp('issue-3790-overlay-');
    final memory = CompanionMemoryOwner(
      CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => _at),
      CompanionLocal.at(root, nowMilliseconds: () => _at),
      nowMilliseconds: () => _at,
    );
    var resident = false;
    var generation = 0;
    var residentAttempts = 0;

    _stubAuxiliaryChannels(messenger);
    messenger.setMockMethodCallHandler(states, (_) async => null);
    messenger.setMockMethodCallHandler(phone, (call) async {
      final args = call.arguments as Map?;
      if (call.method == 'companionScreenState') {
        if (args?['op'] == 'resident') {
          residentAttempts++;
          if (residentAttempts <= 2 && !resident) {
            // Simulate missed/stale resident registration before returning to other app.
            return {
              'enabled': true,
              'resident_active': false,
              'generation': generation,
              'frequency': 'live',
              'vision_enabled': false,
            };
          }
          resident = args?['active'] == true;
          generation++;
        }
        return {
          'enabled': true,
          'resident_active': resident,
          'generation': generation,
          'frequency': 'live',
          'vision_enabled': false,
        };
      }
      if (call.method == 'companionScreenSample') {
        return {'status': 'unknown_application'};
      }
      return null;
    });

    final overlayCtrl = _MutableOverlay(const PetOverlayStatus(showing: false, interactive: true));
    final container = ProviderContainer(
      overrides: [
        operatingSystemProvider.overrideWithValue('android'),
        activeHostProvider.overrideWith(_TestHost.new),
        activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
        companionFloatStoreProvider.overrideWithValue(() async => _Pack(root)),
        companionMemoryOwnerProvider(root.absolute.path).overrideWith((ref) => memory),
        companionSpeakerProvider.overrideWith((ref) {
          final voice = CompanionVoice(const MethodChannel('dsh/companion_voice'));
          final speaker = CompanionSpeaker(voice, () => MockClient((_) async => http.Response('', 200)), () async => root);
          ref.onDispose(() {
            speaker.dispose();
            voice.dispose();
          });
          return speaker;
        }),
        companionEffectiveVoiceProvider.overrideWithValue(
          const CompanionVoiceSettings(on: false, source: CompanionVoiceSource.system),
        ),
        petOverlayProvider.overrideWith(() => overlayCtrl),
        companionAgentProvider.overrideWith((ref) {
          final agent = CompanionAgent(
            ref: ref,
            memoryTransport: () => CompanionLightMemoryTransport(apiKey: () => ''),
            host: () => null,
            client: http.Client.new,
            apiKey: () => '',
          );
          ref.onDispose(agent.dispose);
          return agent;
        }),
        companionInitiativeClockProvider.overrideWithValue(
          () => CompanionInitiativeClock(wallMs: _at, monoMs: 0, offsetMinutes: 480),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      memory.dispose();
      try {
        if (root.existsSync()) await root.delete(recursive: true);
      } on FileSystemException {
        // Windows can keep a brief handle on the temp directory during teardown.
      }
      _clearAuxiliaryChannels(messenger);
    });

    final ownerSub = container.listen(companionAlwaysOnOwnerProvider, (_, _) {});
    addTearDown(ownerSub.close);
    final owner = ownerSub.read();
    await container.read(companionResidencyProvider.notifier).refresh();
    await owner.submit('');
    await pumpEventQueue();
    expect(owner.active, isTrue);
    expect(owner.screen.state.value['resident_active'], false);

    // User switches out from the app to Bilibili -> overlay becomes visible (showing: false -> true).
    overlayCtrl.emit(const PetOverlayStatus(showing: true, interactive: true));
    await pumpEventQueue();

    expect(
      owner.screen.state.value['resident_active'],
      true,
      reason: 'overlay showing false -> true must resume screen watching and re-sync resident state',
    );
  });

  testWidgets('resumeAfterOverlayShown clears inactive delay and capture backoff immediately', (tester) async {
    const phone = MethodChannel('dsh/phone');
    const states = MethodChannel('dsh/companion_screen/state');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var resident = false;
    var generation = 0;
    var sampleStatus = 'inactive';
    var samples = 0;

    messenger.setMockMethodCallHandler(states, (_) async => null);
    messenger.setMockMethodCallHandler(phone, (call) async {
      final args = call.arguments as Map?;
      if (call.method == 'companionScreenState') {
        if (args?['op'] == 'resident') {
          resident = args?['active'] == true;
          generation++;
        }
        return {
          'enabled': true,
          'resident_active': resident,
          'generation': generation,
          'frequency': 'live',
          'vision_enabled': false,
        };
      }
      if (call.method == 'companionScreenSample') {
        if (args?['probe'] == true) {
          return {'status': 'active', 'package_name': 'tv.danmaku.bili'};
        }
        samples++;
        return {'status': sampleStatus, 'package_name': 'tv.danmaku.bili'};
      }
      return null;
    });

    final agent = CompanionAgent(client: http.Client.new, apiKey: () => '');
    final observer = CompanionScreenObserver(agent: agent);
    try {
      observer.start();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(samples, 1);
      // Inactive -> slow 30s cadence.
      await tester.pump(const Duration(seconds: 6));
      expect(samples, 1);

      // Overlay reappears after leaving the app -> immediate return to 2s cadence.
      sampleStatus = 'unknown_application';
      observer.resumeAfterOverlayShown();
      await tester.pump(const Duration(seconds: 2));
      expect(samples, 2);

      // Also clears protected/presentation backoff accumulated on the same app.
      sampleStatus = 'protected';
      await tester.pump(const Duration(seconds: 2));
      expect(samples, 3);
      sampleStatus = 'unknown_application';
      observer.resumeAfterOverlayShown();
      await tester.pump(const Duration(seconds: 2));
      expect(samples, 4);
    } finally {
      observer.dispose();
      await tester.pump();
      agent.dispose();
      messenger.setMockMethodCallHandler(phone, null);
      messenger.setMockMethodCallHandler(states, null);
    }
  });

  test('backs off instead of looping model requests every 2s when presentation fails in live mode', () async {
    const phone = MethodChannel('dsh/phone');
    const states = MethodChannel('dsh/companion_screen/state');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final root = await Directory.systemTemp.createTemp('issue-3790-backoff-');
    final memory = CompanionMemoryOwner(
      CompanionMemoryStore(sqlite3.openInMemory(), nowMilliseconds: () => _at),
      CompanionLocal.at(root, nowMilliseconds: () => _at),
      nowMilliseconds: () => _at,
    );
    var resident = false;
    var generation = 0;
    var classifyRequests = 0;

    // Simulate PetOverlay.companionLine() returning false (e.g. another session bubble blocking overlay).
    _stubAuxiliaryChannels(messenger, acceptCompanionLine: false);
    messenger.setMockMethodCallHandler(states, (_) async => null);
    messenger.setMockMethodCallHandler(phone, (call) async {
      final args = call.arguments as Map?;
      if (call.method == 'companionScreenState') {
        if (args?['op'] == 'resident') {
          resident = args?['active'] == true;
          generation++;
        }
        return {
          'enabled': true,
          'resident_active': resident,
          'generation': generation,
          'frequency': 'live',
          'vision_enabled': false,
          if (args?['op'] == 'permit') 'allowed': true,
        };
      }
      if (call.method == 'companionScreenSample') {
        if (args?['validate'] != null) {
          return {'status': 'valid'};
        }
        if (args?['probe'] == true) {
          return {'status': 'active', 'package_name': 'tv.danmaku.bili'};
        }
        return {
          'status': 'observed',
          'sample_id': 'sample-1',
          'package_name': 'tv.danmaku.bili',
          'app_label': '哔哩哔哩',
          'window_title': '视频',
          'capture_method': 'tree',
          'text': '弹幕很热闹',
          'element_texts': const ['弹幕很热闹'],
          'observed_at_ms': _at,
          'busy': false,
        };
      }
      return null;
    });

    final overlayCtrl = _MutableOverlay(const PetOverlayStatus(showing: true, interactive: true));
    final container = ProviderContainer(
      overrides: [
        operatingSystemProvider.overrideWithValue('android'),
        activeHostProvider.overrideWith(_TestHost.new),
        activeConnectionProvider.overrideWithValue(const AsyncData<HostConnection?>(null)),
        companionFloatStoreProvider.overrideWithValue(() async => _Pack(root)),
        companionMemoryOwnerProvider(root.absolute.path).overrideWith((ref) => memory),
        companionSpeakerProvider.overrideWith((ref) {
          final voice = CompanionVoice(const MethodChannel('dsh/companion_voice'));
          final speaker = CompanionSpeaker(voice, () => MockClient((_) async => http.Response('', 200)), () async => root);
          ref.onDispose(() {
            speaker.dispose();
            voice.dispose();
          });
          return speaker;
        }),
        companionEffectiveVoiceProvider.overrideWithValue(
          const CompanionVoiceSettings(on: false, source: CompanionVoiceSource.system),
        ),
        petOverlayProvider.overrideWith(() => overlayCtrl),
        companionAgentProvider.overrideWith((ref) {
          final agent = CompanionAgent(
            ref: ref,
            memoryTransport: () => CompanionLightMemoryTransport(apiKey: () => ''),
            host: () => null,
            client: () => MockClient((_) async {
              classifyRequests++;
              return _classifySseResponse();
            }),
            apiKey: () => 'sk-test-key',
          );
          ref.onDispose(agent.dispose);
          return agent;
        }),
        companionInitiativeClockProvider.overrideWithValue(
          () => CompanionInitiativeClock(wallMs: _at, monoMs: 0, offsetMinutes: 480),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      memory.dispose();
      try {
        if (root.existsSync()) await root.delete(recursive: true);
      } on FileSystemException {
        // Windows can keep a brief handle on the temp directory during teardown.
      }
      _clearAuxiliaryChannels(messenger);
    });

    await container.read(companionModeProvider.notifier).choose(CompanionMode.light);
    final ownerSub = container.listen(companionAlwaysOnOwnerProvider, (_, _) {});
    addTearDown(ownerSub.close);
    final owner = ownerSub.read();
    await container.read(companionResidencyProvider.notifier).refresh();
    await owner.submit('');
    await pumpEventQueue();
    expect(owner.active, isTrue);

    // Wait for first 2s tick.
    await Future<void>.delayed(const Duration(milliseconds: 2400));
    expect(classifyRequests, 1);

    // 2.2s later on the same app, must NOT immediately burn another model request (should back off >= 4s).
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    expect(
      classifyRequests,
      1,
      reason: 'a rejected presentation must back off instead of looping model requests every 2 seconds',
    );
  });

  testWidgets('re-syncs resident_active on route change after transient start failure', (tester) async {
    const phone = MethodChannel('dsh/phone');
    const states = MethodChannel('dsh/companion_screen/state');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var resident = false;
    var generation = 0;
    var residentAttempts = 0;
    var samples = 0;

    messenger.setMockMethodCallHandler(states, (_) async => null);
    messenger.setMockMethodCallHandler(phone, (call) async {
      final args = call.arguments as Map?;
      if (call.method == 'companionScreenState') {
        if (args?['op'] == 'resident') {
          residentAttempts++;
          if (residentAttempts == 1) {
            throw PlatformException(code: 'busy', message: 'transient');
          }
          resident = args?['active'] == true;
          generation++;
        }
        return {
          'enabled': true,
          'resident_active': resident,
          'generation': generation,
          'frequency': 'live',
          'vision_enabled': false,
        };
      }
      if (call.method == 'companionScreenSample') {
        samples++;
        return {'status': 'unknown_application'};
      }
      return null;
    });

    final agent = CompanionAgent(client: http.Client.new, apiKey: () => '');
    final observer = CompanionScreenObserver(agent: agent);
    try {
      observer.start();
      await tester.pump();
      expect(observer.state.value['resident_active'], isNot(true));

      // Engine/model route changes after restart -> observer should re-sync resident_active without toggling switch.
      agent.modelRouteChanged();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();

      expect(observer.state.value['resident_active'], true);
      expect(samples, greaterThanOrEqualTo(1));
    } finally {
      observer.dispose();
      await tester.pump();
      agent.dispose();
      messenger.setMockMethodCallHandler(phone, null);
      messenger.setMockMethodCallHandler(states, null);
    }
  });

  test('maps every native last_silent_reason to user-visible zh and en copy', () {
    final zh = lookupL10n(const Locale('zh', 'CN'));
    final en = lookupL10n(const Locale('en'));
    for (final reason in const ['no_model', 'quota', 'request_failed', 'permission_required']) {
      expect(companionScreenSilentMessage(zh, reason), isNotNull);
      expect(companionScreenSilentMessage(en, reason), isNotNull);
    }
    expect(companionScreenSilentMessage(zh, null), isNull);
    expect(companionScreenSilentMessage(zh, 'unknown'), isNull);
  });
}
