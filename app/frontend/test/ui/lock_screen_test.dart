import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'package:archangel/services/archangeld_connection.dart';
import 'package:archangel/services/server_registry.dart';
import 'package:archangel/services/wireguard_controller.dart';
import 'package:archangel/ui/boot/lock_screen.dart';
import 'package:archangel/ui/theme.dart';

import '../test_utils.dart';

const _sampleWgConfig1 = '''
[Interface]
PrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
Address = 10.10.0.2/24

[Peer]
PublicKey = BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB=
Endpoint = 203.0.113.10:51820
AllowedIPs = 10.10.0.0/24
''';

const _sampleWgConfig2 = '''
[Interface]
PrivateKey = AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=
Address = 10.10.0.3/24

[Peer]
PublicKey = CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC=
Endpoint = 203.0.113.20:51820
AllowedIPs = 10.10.0.0/24
''';

class _FakeWireGuardController extends WireGuardController {
  TunnelStatus _fakeStatus = TunnelStatus.disconnected;
  int connectCalls = 0;

  @override
  TunnelStatus get status => _fakeStatus;

  @override
  bool get isPaired => true;

  @override
  Future<void> pair(String wgQuickText) async {}

  @override
  Future<void> unpair() async {}

  @override
  Future<void> connect() async {
    connectCalls++;
    _fakeStatus = TunnelStatus.connected;
    notifyListeners();
  }

  @override
  Future<void> disconnect() async {
    _fakeStatus = TunnelStatus.disconnected;
    notifyListeners();
  }
}

Future<({ServerRegistry registry, _FakeWireGuardController wg, ArchangeldConnection backend})> _pumpLockScreen(
  WidgetTester tester, {
  Size size = const Size(1400, 900),
  required VoidCallback onUnlocked,
  bool serverReachable = true,
  bool autoConnect = true,
}) async {
  final registry = ServerRegistry();
  final wg = _FakeWireGuardController();
  final client = MockClient((req) async {
    if (serverReachable) {
      return http.Response('{"status":"ok","version":"0.8.0"}', 200);
    }
    return http.Response('down', 503);
  });
  final backend = ArchangeldConnection(client: client);

  await tester.runAsync(() async {
    await useTempKvStore();
    await registry.add(
      ServerProfile(
        id: 'srv-1',
        name: 'Primary VPS',
        host: '10.10.0.1:8443',
        token: 'tok-1',
        wgConfig: _sampleWgConfig1,
        sshHost: '203.0.113.10',
        createdAt: DateTime(2026),
      ),
      activate: true,
    );
    await registry.add(
      ServerProfile(
        id: 'srv-2',
        name: 'Staging Node',
        host: '10.10.0.1:8443',
        token: 'tok-2',
        wgConfig: _sampleWgConfig2,
        sshHost: '203.0.113.20',
        createdAt: DateTime(2026),
      ),
      activate: false,
    );
    await backend.pair(host: '10.10.0.1:8443', token: 'tok-1');
  });

  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ServerRegistry>.value(value: registry),
        ChangeNotifierProvider<WireGuardController>.value(value: wg),
        ChangeNotifierProvider<ArchangeldConnection>.value(value: backend),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: LockScreen(onUnlocked: onUnlocked, autoConnect: autoConnect),
      ),
    ),
  );

  return (registry: registry, wg: wg, backend: backend);
}

void main() {
  testWidgets('showcases servers, connects in background, and unlocks on tap', (tester) async {
    var unlocked = false;
    final state = await _pumpLockScreen(tester, onUnlocked: () => unlocked = true);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Primary VPS'), findsWidgets);
    expect(find.text('Staging Node'), findsOneWidget);
    expect(find.text('Connected to Primary VPS · Ready'), findsOneWidget);
    expect(state.backend.reachable, isTrue);

    await tester.tap(find.byKey(const ValueKey('lock-unlock-btn')));
    await tester.pump();
    expect(unlocked, isTrue);
  });

  testWidgets('auto-connects WireGuard tunnel when initially unreachable', (tester) async {
    var unlocked = false;
    final state = await _pumpLockScreen(tester, onUnlocked: () => unlocked = true, serverReachable: false);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(state.wg.connectCalls, 1);
    expect(find.text('Tunnel up · Reaching Primary VPS…'), findsOneWidget);

    // After the 3rd failed health check, Retry appears.
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('lock-retry-btn')), findsOneWidget);
    expect(unlocked, isFalse);
  });

  testWidgets('clicking an inactive server switches active server', (tester) async {
    final state = await _pumpLockScreen(tester, onUnlocked: () {}, autoConnect: false);
    await tester.pump();

    expect(state.registry.activeId, 'srv-1');
    await tester.tap(find.byKey(const ValueKey('lock-server-srv-2')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(state.registry.activeId, 'srv-2');
  });

  testWidgets('renders cleanly at narrow phone and wide desktop sizes', (tester) async {
    for (final size in [const Size(390, 844), const Size(1400, 900)]) {
      await _pumpLockScreen(tester, size: size, onUnlocked: () {}, autoConnect: false);
      await tester.pump(const Duration(milliseconds: 50));
    }
  });
}
