import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/services/askpass_broker.dart';
import 'package:forward_port/features/port_forwarding/services/credential_store.dart';

Future<String> ask(int port, String token) async {
  final s = await Socket.connect(InternetAddress.loopbackIPv4, port);
  s.write('$token\n');
  await s.flush();
  final reply = await utf8.decoder.bind(s).join();
  s.destroy();
  return reply;
}

void main() {
  late AskpassBroker broker;
  setUp(() => broker = AskpassBroker());
  tearDown(() => broker.close());

  group('AskpassBroker', () {
    test('valid token gets the secret exactly once', () async {
      final g = await broker.issue(() async => 'p@ss wörd');
      expect(await ask(g.port, g.token), 'p@ss wörd\n');
      expect(await ask(g.port, g.token), isEmpty, reason: 'tokens are single-use');
    });

    test('unknown or malformed tokens get nothing, and the secret is not read', () async {
      var reads = 0;
      final g = await broker.issue(() async {
        reads++;
        return 'secret';
      });
      expect(await ask(g.port, 'f' * 64), isEmpty);
      expect(await ask(g.port, 'short'), isEmpty);
      expect(reads, 0);
      expect(await ask(g.port, g.token), 'secret\n');
    });

    test('expired tokens are refused', () async {
      final b = AskpassBroker(tokenLifetime: Duration.zero);
      addTearDown(b.close);
      final g = await b.issue(() async => 'secret');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(await ask(g.port, g.token), isEmpty);
    });

    test('tokens are random 256-bit hex', () async {
      final a = await broker.issue(() async => 'x');
      final b = await broker.issue(() async => 'x');
      expect(a.token, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(a.token, isNot(b.token));
      expect(a.port, b.port);
    });
  });

  test('real bash askpass helper fetches the secret through the broker', () async {
    final tmp = await Directory.systemTemp.createTemp('etolv_askpass');
    addTearDown(() => tmp.delete(recursive: true));
    final path = await AskpassHelper.write(tmp.path);
    final g = await broker.issue(() async => 'k3y Phr@se!');
    final r = await Process.run(
      path,
      ['Enter passphrase for key:'],
      environment: {AskpassHelper.portEnv: '${g.port}', AskpassHelper.tokenEnv: g.token},
    );
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(r.stdout, 'k3y Phr@se!\n');

    final again = await Process.run(
      path,
      const [],
      environment: {AskpassHelper.portEnv: '${g.port}', AskpassHelper.tokenEnv: g.token},
    );
    expect(again.exitCode, isNot(0), reason: 'used token must not work twice');
  }, skip: !Platform.isLinux ? 'bash helper is Linux-only' : false);

  group('SecureStorageCredentialStore', () {
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    test('save / exists / delete, and askpass env never contains the secret', () async {
      final tmp = await Directory.systemTemp.createTemp('etolv_store');
      addTearDown(() => tmp.delete(recursive: true));
      final store = SecureStorageCredentialStore(broker: broker, helperDir: tmp.path);
      const target = 'Etolv-PortForward-SSH:bob@10.8.0.1:22';

      expect(await store.unavailableReason(), isNull);
      expect(await store.exists(target), isFalse);
      await store.save(target, 'bob', 's3cr3t');
      expect(await store.exists(target), isTrue);

      final env = await store.askpassEnvironment(target);
      expect(env.values.join(' '), isNot(contains('s3cr3t')));
      expect(env['SSH_ASKPASS_REQUIRE'], 'force');
      expect(await ask(int.parse(env[AskpassHelper.portEnv]!), env[AskpassHelper.tokenEnv]!), 's3cr3t\n');

      await store.delete(target);
      expect(await store.exists(target), isFalse);
    });
  });
}
