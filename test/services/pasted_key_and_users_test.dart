import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/services/local_ssh_server.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_key_inspector.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_key_tools.dart';
import 'package:forward_port/features/port_forwarding/services/windows_errors.dart';
import 'package:forward_port/l10n/strings.dart';

Matcher _fails(String message) =>
    throwsA(isA<WindowsCommandException>().having((e) => e.message(S.en), 'message', message));

void main() {
  group('pasted private key', () {
    const pem = '-----BEGIN RSA PRIVATE KEY-----\nMIIEow==\n-----END RSA PRIVATE KEY-----';

    test('normalizes Windows line endings and surrounding text', () {
      final out = SshKeyTools.normalizePastedKey('  copied:\r\n$pem\r\n\r\n'.replaceAll('\n', '\r\n'));
      expect(out, '$pem\n');
      expect(SshKeyInspector.protectionOf(out), KeyProtection.none);
    });

    test('rejects public keys, PuTTY keys and junk with a clear reason', () {
      expect(() => SshKeyTools.normalizePastedKey('ssh-ed25519 AAAAC3Nza me@pc'), _fails(S.en.pastedKeyIsPublic));
      expect(
        () => SshKeyTools.normalizePastedKey('PuTTY-User-Key-File-3: ssh-ed25519\nEncryption: none'),
        _fails(S.en.pastedKeyPutty),
      );
      expect(() => SshKeyTools.normalizePastedKey('hello'), _fails(S.en.pastedKeyInvalid));
    });

    test('file names are made safe', () {
      expect(SshKeyTools.keyFileName('etolv_Office server/../x_key'), 'etolv_Office_server_.._x_key');
      expect(SshKeyTools.keyFileName('../..'), 'etolv_key');
      expect(SshKeyTools.keyFileName(''), 'etolv_key');
    });

    test('real system: saved with 600 permissions, same key reused, different key never overwrites', () async {
      final keygen = Process.runSync('which', ['ssh-keygen']).stdout.toString().trim();
      final tmp = await Directory.systemTemp.createTemp('etolv_paste');
      addTearDown(() => tmp.delete(recursive: true));
      final tools = SshKeyTools(isWindows: false);
      Future<String> newKey(String name) async {
        Process.runSync(keygen, ['-q', '-t', 'ed25519', '-N', '', '-f', '${tmp.path}/$name']);
        return File('${tmp.path}/$name').readAsString();
      }

      final a = await newKey('a');
      final b = await newKey('b');
      final ssh = '${tmp.path}/.ssh';

      final p1 = await tools.savePastedKey(a.replaceAll('\n', '\r\n'), 'office', sshDir: ssh);
      expect(p1, '$ssh/office');
      expect((await File(p1).stat()).modeString(), 'rw-------');
      expect(await SshKeyInspector.inspect(p1), KeyProtection.none);
      // ssh-keygen accepts the saved file.
      expect(Process.runSync(keygen, ['-y', '-f', p1]).exitCode, 0);

      expect(await tools.savePastedKey(a, 'office', sshDir: ssh), p1, reason: 'same key: same file');
      final p2 = await tools.savePastedKey(b, 'office', sshDir: ssh);
      expect(p2, '$ssh/office_2');
      expect(await File(p1).readAsString(), a, reason: 'first key untouched');
    }, skip: !Platform.isLinux || Process.runSync('which', ['ssh-keygen']).exitCode != 0 ? 'needs ssh-keygen' : false);
  });

  group('who can log in', () {
    test('no filters: anyone', () {
      final s = SshdConfigParser.parse('Port 22\n');
      expect(s.restrictsUsers, isFalse);
      expect(s.userAllowed('mena'), isTrue);
    });

    test('AllowUsers accumulates across lines, supports patterns and user@host', () {
      final s = SshdConfigParser.parse('AllowUsers alice bob@10.8.0.*\nAllowUsers dev-*\nMatch User x\nAllowUsers x\n');
      expect(s.allowUsers, ['alice', 'bob@10.8.0.*', 'dev-*']);
      expect(s.userAllowed('alice'), isTrue);
      expect(s.userAllowed('BOB'), isTrue, reason: 'case-insensitive like Windows');
      expect(s.userAllowed('dev-mena'), isTrue);
      expect(s.userAllowed('x'), isFalse, reason: 'Match blocks are not global');
      expect(s.userAllowed(r'CORP\alice'), isTrue, reason: 'domain prefix ignored');
    });

    test('DenyUsers wins; groups mean "depends"', () {
      expect(SshdConfigParser.parse('DenyUsers root mena\n').userAllowed('mena'), isFalse);
      expect(SshdConfigParser.parse('AllowGroups sshusers\n').userAllowed('mena'), isNull);
    });
  });
}
