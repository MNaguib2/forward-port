import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/services/local_ssh_server.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_key_inspector.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_key_tools.dart';

void main() {
  group('SshdConfigParser', () {
    test('OpenSSH defaults when nothing is set', () {
      final s = SshdConfigParser.parse('# all commented\n#Port 22\n');
      expect(s.ports, [22]);
      expect(s.passwordAuthentication, isTrue);
      expect(s.pubkeyAuthentication, isTrue);
      expect(s.localForwardingAllowed, isTrue);
    });

    test('first value wins (Ubuntu drop-in disables passwords before the main file)', () {
      final s = SshdConfigParser.parse('''
# from sshd_config.d/50-cloud-init.conf (Include comes first)
PasswordAuthentication no
Port 2222
Port 2223
PasswordAuthentication yes
PubkeyAuthentication yes
AllowTcpForwarding local
''');
      expect(s.passwordAuthentication, isFalse);
      expect(s.ports, [2222, 2223]);
      expect(s.allowTcpForwarding, 'local');
      expect(s.localForwardingAllowed, isTrue);
    });

    test('Match blocks do not change global settings; Windows admin keys file is found', () {
      final s = SshdConfigParser.parse('''
AuthorizedKeysFile .ssh/authorized_keys
PasswordAuthentication yes
Match Group administrators
       AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys
       PasswordAuthentication no
''');
      expect(s.passwordAuthentication, isTrue);
      expect(s.authorizedKeysFiles, ['.ssh/authorized_keys']);
      expect(s.adminAuthorizedKeysFile, '__PROGRAMDATA__/ssh/administrators_authorized_keys');
    });

    test('forwarding disabled is detected', () {
      expect(SshdConfigParser.parse('AllowTcpForwarding no').localForwardingAllowed, isFalse);
      expect(SshdConfigParser.parse('AllowTcpForwarding remote').localForwardingAllowed, isFalse);
    });

    test('authorized_keys counting ignores comments and blank lines', () {
      expect(LocalSshServerInspector.countKeys('# c\n\nssh-ed25519 AAA a\nssh-rsa BBB b\n'), 2);
    });
  });

  group('SshKeyTools', () {
    test('strong passwords: requested length, every character class, no repeats between calls', () {
      final tools = SshKeyTools();
      final p = tools.generatePassword(length: 20);
      expect(p, hasLength(20));
      expect(p, matches(RegExp('[a-z]')));
      expect(p, matches(RegExp('[A-Z]')));
      expect(p, matches(RegExp('[2-9]')));
      expect(p, matches(RegExp(r'[!@#%^*\-_=+?]')));
      expect(p, isNot(matches(RegExp('[O0lI1]'))));
      expect(tools.generatePassword(), isNot(tools.generatePassword()));
      expect(tools.generatePassword(symbols: false), matches(RegExp(r'^[A-Za-z0-9]+$')));
    });

    test('real system: generate with passphrase, authorize once, export with 600 permissions', () async {
      final tmp = await Directory.systemTemp.createTemp('etolv_keytools');
      addTearDown(() => tmp.delete(recursive: true));
      final tools = SshKeyTools();
      final keygen = Process.runSync('which', ['ssh-keygen']).stdout.toString().trim();

      final key = await tools.generate(
        keygenPath: keygen,
        type: SshKeyType.ed25519,
        comment: 'etolv test key',
        passphrase: 'correct horse battery',
      );
      addTearDown(key.discard);
      expect(key.publicKey, startsWith('ssh-ed25519 '));
      expect(key.publicKey, endsWith('etolv test key'));
      expect(key.fingerprint, startsWith('SHA256:'));
      expect(await SshKeyInspector.inspect(key.privateKeyPath), KeyProtection.passphrase);
      expect(key.suggestedFileName, 'id_ed25519_etolv_test_key');

      final authorized = '${tmp.path}/home/.ssh/authorized_keys';
      expect(await tools.authorize(key.publicKey, authorized), isTrue);
      expect(await tools.authorize(key.publicKey, authorized), isFalse, reason: 'no duplicates');
      expect(LocalSshServerInspector.countKeys(await File(authorized).readAsString()), 1);
      expect((await File(authorized).stat()).modeString(), 'rw-------');

      final dest = '${tmp.path}/exported_key';
      await tools.exportPrivateKey(key, dest);
      expect((await File(dest).stat()).modeString(), 'rw-------');
      expect((await File('$dest.pub').readAsString()).trim(), key.publicKey);
      // The exported key really opens with the passphrase.
      final check = await Process.run(keygen, ['-y', '-P', 'correct horse battery', '-f', dest]);
      expect(check.exitCode, 0, reason: '${check.stderr}');
      expect(check.stdout.toString().trim(), startsWith('ssh-ed25519 '));

      await key.discard();
      expect(await File(key.privateKeyPath).exists(), isFalse, reason: 'temp copy is deleted');
    }, skip: !Platform.isLinux || Process.runSync('which', ['ssh-keygen']).exitCode != 0 ? 'needs ssh-keygen' : false);
  });
}
