import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/app/app_controller.dart';
import 'package:forward_port/features/port_forwarding/data/app_settings_repository.dart';
import 'package:forward_port/features/port_forwarding/ui/widgets/etolv_header.dart';
import 'package:forward_port/main.dart';

import '../fakes/fake_ssh.dart';
import '../fakes/fake_windows.dart';
import '../fakes/test_controller.dart';

void main() {
  late Directory tmp;

  setUp(() async => tmp = await Directory.systemTemp.createTemp('etolv_ui'));
  tearDown(() async => tmp.delete(recursive: true));

  Future<(AppController, SshRig)> pumpApp(WidgetTester tester, {ForwardingMode mode = ForwardingMode.direct}) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    late AppController app;
    late SshRig rig;
    await tester.runAsync(() async {
      app = AppController(settings: AppSettingsRepository(file: File('${tmp.path}/settings.json')), isWindows: true);
      await app.load();
      app.setMode(mode);
      app.setLanguage('en');
      rig = await SshRig.create(tmp);
      final direct = buildTestController(FakeWindows(), storage: File('${tmp.path}/rules.json'), loopbackPort: 1);
      final thisPc = rig.thisPc();
      await thisPc.refresh();
      await tester.pumpWidget(EtolvPortForwardApp(app: app, direct: direct, ssh: rig.profiles(), thisPc: thisPc));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    addTearDown(() => tester.runAsync(rig.dispose));
    return (app, rig);
  }

  Finder button(String text) =>
      find.ancestor(of: find.text(text), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));

  testWidgets('direct mode: etolv branding and gated stages', (tester) async {
    await pumpApp(tester);

    expect(find.byType(EtolvLogo), findsOneWidget);
    expect(find.text('Port Forwarding Manager'), findsOneWidget);
    expect(find.text('Check Destination'), findsOneWidget);
    expect(find.text('Verify that the destination port is open first.'), findsOneWidget);
    expect(find.text('Administrator'), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(button('Check Destination')).onPressed, isNull);

    await tester.enterText(find.widgetWithText(TextFormField, 'Destination IP address'), '192.168.1.100');
    await tester.enterText(find.widgetWithText(TextFormField, 'Destination port'), '3000');
    await tester.pump();
    expect(tester.widget<ButtonStyleButton>(button('Check Destination')).onPressed, isNotNull);
  });

  testWidgets('mode switch shows the three SSH sections', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('SSH Tunnel (Multi-Forwarding)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('SSH server connection'), findsOneWidget);
    expect(find.text('Port forwarding rules'), findsOneWidget);
    expect(find.text('Active tunnels'), findsOneWidget);
    expect(find.text('Test SSH Connection'), findsOneWidget);
    expect(find.text('Start All Tunnels'), findsOneWidget);
    expect(find.text('OpenSSH 9.5'), findsOneWidget);
  });

  testWidgets('ssh mode: several connections and the This PC view', (tester) async {
    await pumpApp(tester, mode: ForwardingMode.ssh);
    expect(find.text('Server 1'), findsWidgets);
    expect(find.text('Connection name'), findsOneWidget);
    expect(find.text('Browse…'), findsOneWidget);

    await tester.tap(find.text('Add connection'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
    expect(find.text('Server 2'), findsWidgets);
    expect(find.textContaining('Connections (0/2)'), findsOneWidget);

    await tester.tap(find.text('This PC — SSH client & server'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 800)));
    await tester.pump();
    expect(find.text('SSH client on this PC'), findsOneWidget);
    expect(find.text('SSH server on this PC'), findsOneWidget);
    expect(find.text('Generate key pair…'), findsOneWidget);
    expect(find.text('Generate strong password…'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Generate strong password…'));
    await tester.pumpAndSettle();
    expect(find.text('Strong password'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  });

  testWidgets('Arabic switches text and layout direction', (tester) async {
    final (app, _) = await pumpApp(tester, mode: ForwardingMode.ssh);
    app.setLanguage('ar');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('مدير توجيه المنافذ'), findsOneWidget);
    expect(find.text('الاتصال بخادم SSH'), findsOneWidget);
    expect(find.text('تشغيل جميع الأنفاق'), findsOneWidget);
    final dir = Directionality.of(tester.element(find.text('مدير توجيه المنافذ')));
    expect(dir, TextDirection.rtl);

    app.setLanguage('en');
    await tester.pump();
    expect(find.text('Port Forwarding Manager'), findsOneWidget);
  });
}
