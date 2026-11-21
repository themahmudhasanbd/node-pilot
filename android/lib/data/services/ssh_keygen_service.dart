import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pinenacl/ed25519.dart' show SigningKey;

class GeneratedKeyPair {
  /// One-line OpenSSH public key: `ssh-ed25519 <base64> <comment>`.
  /// Paste this into the server's `~/.ssh/authorized_keys`.
  final String publicKey;

  /// Unencrypted OpenSSH private key (openssh-key-v1 container).
  /// Import this into Node Pailot as the server's private key.
  final String privateKeyPem;

  const GeneratedKeyPair({required this.publicKey, required this.privateKeyPem});
}

/// Real ED25519 SSH keypair generation.
///
/// The dashboard's keygen tool used to fabricate a fake "public key" from a
/// timestamp — pasting it into authorized_keys never worked. This service
/// generates a genuine Ed25519 keypair via NaCl (pinenacl, already part of
/// the dependency graph through dartssh2) and serialises it to the OpenSSH
/// wire formats:
///   public  — `ssh-ed25519 <b64-blob> <comment>`
///   private — unencrypted `openssh-key-v1` container (same format
///             `ssh-keygen -N "" -t ed25519` writes, cipher/kdf = none).
class SshKeygenService {
  SshKeygenService._();

  static GeneratedKeyPair generateEd25519({String comment = 'node-pailot@device'}) {
    final key = SigningKey.generate();

    final seed = Uint8List.fromList(key.seed);
    final pub = Uint8List.fromList(List<int>.from(key.verifyKey));
    if (seed.length != 32 || pub.length != 32) {
      throw StateError('Unexpected Ed25519 key material length');
    }

    return fromMaterial(seed: seed, pub: pub, comment: comment);
  }

  /// Serialises an existing Ed25519 [seed] + [pub] pair into OpenSSH formats.
  /// Exposed for testing: a known-good reference keypair can be round-tripped
  /// through the encoder to isolate encoding vs. material problems.
  static GeneratedKeyPair fromMaterial({
    required Uint8List seed,
    required Uint8List pub,
    String comment = 'node-pailot@device',
  }) {
    final pubBlob = _concat(_s('ssh-ed25519'), _string(pub));
    final privBlob = _buildPrivateBlob(seed, pub, comment);
    final container = _container(pubBlob, privBlob);

    final pubLine = 'ssh-ed25519 ${base64Encode(pubBlob)} $comment';
    // NOTE: the trailing newline after the END marker is REQUIRED — without
    // it ssh-keygen fails with "error in libcrypto" (verified experimentally).
    final pem = '-----BEGIN OPENSSH PRIVATE KEY-----\n'
        '${_wrap64(base64Encode(container))}\n'
        '-----END OPENSSH PRIVATE KEY-----\n';

    return GeneratedKeyPair(publicKey: pubLine, privateKeyPem: pem);
  }

  /// Private-key payload inside the openssh-key-v1 container.
  static Uint8List _buildPrivateBlob(Uint8List seed, Uint8List pub, String comment) {
    final rnd = Random.secure();
    final check = _uint32(rnd.nextInt(1 << 32));

    final body = _concat(
      check,
      check,
      _s('ssh-ed25519'),
      _string(pub),
      // OpenSSH stores the ed25519 "private key" as seed || public key (64B).
      _string(_concat(seed, pub)),
      _string(utf8.encode(comment)),
    );

    // Padding: 1,2,3,… until the blob is a multiple of 8 bytes.
    final padLen = (8 - (body.length % 8)) % 8;
    final padding = List<int>.generate(padLen, (i) => i + 1);
    return _concat(body, Uint8List.fromList(padding));
  }

  /// Outer openssh-key-v1 container (cipher = none, kdf = none).
  static Uint8List _container(Uint8List pubBlob, Uint8List privBlob) {
    return _concat(
      Uint8List.fromList(utf8.encode('openssh-key-v1')),
      Uint8List.fromList([0]), // NUL terminator of the magic string
      _s('none'), // ciphername
      _s('none'), // kdfname
      _string(const []), // kdfoptions (empty)
      _uint32(1), // number of keys
      _string(pubBlob),
      _string(privBlob),
    );
  }

  static Uint8List _string(List<int> data) {
    final len = data.length;
    final header = ByteData(4)..setUint32(0, len, Endian.big);
    return _concat(Uint8List.view(header.buffer), Uint8List.fromList(data));
  }

  /// Length-prefixed UTF-8 string field.
  static Uint8List _s(String value) => _string(utf8.encode(value));

  static Uint8List _uint32(int value) {
    final b = ByteData(4)..setUint32(0, value & 0xFFFFFFFF, Endian.big);
    return Uint8List.view(b.buffer);
  }

  static Uint8List _concat(Uint8List a, [Uint8List? b, Uint8List? c, Uint8List? d,
      Uint8List? e, Uint8List? f, Uint8List? g, Uint8List? h, Uint8List? i]) {
    final parts = [a, b, c, d, e, f, g, h, i].whereType<Uint8List>().toList();
    final total = parts.fold<int>(0, (n, p) => n + p.length);
    final out = Uint8List(total);
    var offset = 0;
    for (final p in parts) {
      out.setRange(offset, offset + p.length, p);
      offset += p.length;
    }
    return out;
  }

  static String _wrap64(String b64) {
    final chunks = <String>[];
    for (var i = 0; i < b64.length; i += 64) {
      chunks.add(b64.substring(i, i + 64 > b64.length ? b64.length : i + 64));
    }
    return chunks.join('\n');
  }
}
