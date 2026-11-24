import 'package:flutter_test/flutter_test.dart';
import 'package:forward_port/features/port_forwarding/models/ssh_connection_config.dart';
import 'package:forward_port/features/port_forwarding/services/ssh_command_builder.dart';

void main() {
  group('SshValidators.username with spaces', () {
    test('accepts Windows account names that contain spaces', () {
      for (final u in ['John Smith', 'ACME\\John Smith', 'john', 'pcA-user', 'DOMAIN\\user', 'محمد علي']) {
        expect(SshValidators.username(u), isNull, reason: u);
      }
    });

    test('trims and collapses repeated spaces', () {
      expect(SshValidators.normalizeUsername('  John   Smith '), 'John Smith');
      expect(SshValidators.username('  John   Smith '), isNull);
    });

    test('still rejects option-like and malformed names', () {
      for (final u in ['-oProxyCommand=x', 'a@b', 'a;b', 'John\\', '\\John']) {
        expect(SshValidators.username(u), isNotNull, reason: u);
      }
    });
  });

  group('SshValidators.keyPath with spaces', () {
    test('strips quotes from "Copy as path"', () {
      const quoted = r'"C:\Users\John Smith\.ssh\id_ed25519"';
      expect(SshValidators.normalizeKeyPath(quoted), r'C:\Users\John Smith\.ssh\id_ed25519');
      expect(SshValidators.normalizeKeyPath(" '/home/u/my keys/id' "), '/home/u/my keys/id');
      expect(SshValidators.keyPath(quoted), isNull);
    });
  });

  group('SshCommandBuilder with spaces', () {
    const c = SshConnectionConfig(
      host: '10.8.0.1',
      username: 'John Smith',
      privateKeyPath: r'"C:\Users\John Smith\.ssh\id_ed25519"',
    );

    test('username and key path stay single argv entries, without quotes', () {
      final args = SshCommandBuilder.tunnel(c, const []);
      expect(args[args.indexOf('-l') + 1], 'John Smith');
      expect(args[args.indexOf('-i') + 1], r'C:\Users\John Smith\.ssh\id_ed25519');
    });

    test('preview quotes a user name with a space', () {
      expect(SshCommandBuilder.preview(c, const []), contains('"John Smith"@10.8.0.1'));
    });
  });
}
