import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Whether a private key file is protected by a passphrase.
enum KeyProtection {
  /// Plain key: ssh can use it without asking anything.
  none,

  /// Encrypted: ssh needs the passphrase to load it.
  passphrase,

  /// File missing, unreadable or in a format not recognised here.
  unknown,
}

/// Reads private key files to tell whether they need a passphrase. Only the
/// unencrypted header is inspected; nothing is decrypted.
class SshKeyInspector {
  const SshKeyInspector._();

  static Future<KeyProtection> inspect(String path) async {
    final p = path.trim();
    if (p.isEmpty) return KeyProtection.unknown;
    try {
      final file = File(p);
      // Private keys are a few KB; anything huge is not a key.
      if (!await file.exists() || await file.length() > 256 * 1024) return KeyProtection.unknown;
      return protectionOf(await file.readAsString());
    } catch (_) {
      return KeyProtection.unknown;
    }
  }

  /// Pure classification of a key file's text (unit-testable).
  static KeyProtection protectionOf(String content) {
    // Classic PEM ("BEGIN RSA/EC/DSA PRIVATE KEY") and PKCS#8.
    if (content.contains('-----BEGIN ENCRYPTED PRIVATE KEY-----')) return KeyProtection.passphrase;
    if (RegExp(r'-----BEGIN [A-Z ]*PRIVATE KEY-----').hasMatch(content) &&
        !content.contains('BEGIN OPENSSH PRIVATE KEY')) {
      return content.contains('Proc-Type: 4,ENCRYPTED') ? KeyProtection.passphrase : KeyProtection.none;
    }

    // OpenSSH format: base64 of "openssh-key-v1\0" + string ciphername + ...
    final m = RegExp(r'-----BEGIN OPENSSH PRIVATE KEY-----([\s\S]*?)-----END OPENSSH PRIVATE KEY-----')
        .firstMatch(content);
    if (m != null) {
      try {
        final bytes = base64.decode(m.group(1)!.replaceAll(RegExp(r'\s'), ''));
        const magic = 'openssh-key-v1\x00';
        if (bytes.length < magic.length + 4 || ascii.decode(bytes.sublist(0, magic.length)) != magic) {
          return KeyProtection.unknown;
        }
        final len = ByteData.sublistView(bytes, magic.length, magic.length + 4).getUint32(0);
        final start = magic.length + 4;
        if (len > 64 || bytes.length < start + len) return KeyProtection.unknown;
        final cipher = ascii.decode(bytes.sublist(start, start + len), allowInvalid: true);
        return cipher == 'none' ? KeyProtection.none : KeyProtection.passphrase;
      } on FormatException {
        return KeyProtection.unknown;
      }
    }
    return KeyProtection.unknown;
  }
}
