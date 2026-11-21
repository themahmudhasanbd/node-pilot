// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:node_pailot/data/services/ssh_keygen_service.dart';

/// The dashboard "SSH Keypair Generator" used to fabricate a fake public key
/// from a timestamp — it NEVER worked when added to authorized_keys.
///
/// These tests prove the generated pair is a REAL OpenSSH Ed25519 keypair by
/// validating it with the system's `ssh-keygen` (same tool users will use
/// server-side):
///   - `ssh-keygen -y -f <priv>` derives the public key from the private key
///     and fails on ANY format/corruption problem.
///   - The derived public key must match the one we ship.
void main() {
  test('generated ED25519 keypair is a valid OpenSSH pair (ssh-keygen verified)',
      () {
    final kp = SshKeygenService.generateEd25519(comment: 'node-pailot-test');

    // Public line structure: ssh-ed25519 <b64> <comment>
    expect(kp.publicKey.startsWith('ssh-ed25519 '), isTrue,
        reason: 'public key must use the ssh-ed25519 algorithm id');
    final pubParts = kp.publicKey.split(' ');
    expect(pubParts.length, greaterThanOrEqualTo(2));

    final tmpDir = Directory.systemTemp.createTempSync('np_keygen_test');
    try {
      final privFile = File('${tmpDir.path}/id_ed25519');
      privFile.writeAsStringSync(kp.privateKeyPem, mode: FileMode.write);
      // ssh-keygen enforces 0600 on private key files.
      Process.runSync('chmod', ['600', privFile.path]);

      final derived = Process.runSync('ssh-keygen', ['-y', '-f', privFile.path]);
      if (derived.exitCode != 0) {
        fail('ssh-keygen rejected the private key:\n${derived.stderr}');
      }
      final derivedPub = derived.stdout.toString().trim();
      // ssh-keygen 9.x `-y` preserves the comment; compare algorithm + key.
      expect(derivedPub.split(' ').take(2).join(' '),
          equals(kp.publicKey.split(' ').take(2).join(' ')),
          reason: 'public key must match the one derived from the private key');

      // Fingerprint parse = another full-format validation.
      final fp = Process.runSync(
          'ssh-keygen', ['-lf', privFile.path]);
      expect(fp.exitCode, 0, reason: 'ssh-keygen -lf failed:\n${fp.stderr}');
      expect(fp.stdout.toString(), contains('ED25519'));
    } finally {
      tmpDir.deleteSync(recursive: true);
    }
  });

  test('each generation produces a unique, non-deterministic keypair', () {
    final a = SshKeygenService.generateEd25519();
    final b = SshKeygenService.generateEd25519();
    expect(a.privateKeyPem, isNot(equals(b.privateKeyPem)));
    expect(a.publicKey, isNot(equals(b.publicKey)));
  });

  test('PEM body is 64-char wrapped (last line shorter) and decodes cleanly', () {
    final kp = SshKeygenService.generateEd25519();
    final body = kp.privateKeyPem
        .split('\n')
        .where((l) => l.isNotEmpty && !l.startsWith('-----'))
        .toList();
    expect(body.length, greaterThanOrEqualTo(2));
    for (final line in body.take(body.length - 1)) {
      expect(line.length, 64, reason: 'all PEM body lines except the last wrap at 64');
    }
    expect(body.last.length, lessThanOrEqualTo(64));
    // Decodes cleanly.
    final decoded = base64Decode(body.join());
    expect(decoded.length, greaterThan(200));
    // openssh-key-v1 magic.
    expect(String.fromCharCodes(decoded.take(14)), 'openssh-key-v1');
  });
}
