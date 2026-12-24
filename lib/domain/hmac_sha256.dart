/// Pure-Dart SHA-256 + HMAC-SHA256 (zero external dependencies).
///
/// Exists for exactly one job: verifying the server-time attestation
/// signature when a secret is provisioned (FA-02). The canonical
/// payload format is owned by the server-time Edge Function
/// (`ratchet90-time-v1|...`); this file is only the primitive, tested
/// against published vectors.
library;

import 'dart:convert';

const List<int> _k = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

int _rotr(int value, int bits) {
  return ((value >> bits) | (value << (32 - bits))) & 0xffffffff;
}

/// SHA-256 digest of [message] as raw bytes.
List<int> sha256Bytes(List<int> message) {
  final List<int> hash = <int>[
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];
  final int bitLength = message.length * 8;
  final List<int> padded = List<int>.of(message)..add(0x80);
  while (padded.length % 64 != 56) {
    padded.add(0);
  }
  for (int i = 7; i >= 0; i--) {
    padded.add((bitLength >> (8 * i)) & 0xff);
  }
  final List<int> w = List<int>.filled(64, 0);
  for (int chunk = 0; chunk < padded.length; chunk += 64) {
    for (int i = 0; i < 16; i++) {
      final int offset = chunk + i * 4;
      w[i] = (padded[offset] << 24) |
          (padded[offset + 1] << 16) |
          (padded[offset + 2] << 8) |
          padded[offset + 3];
    }
    for (int i = 16; i < 64; i++) {
      final int s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
      final int s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    int a = hash[0];
    int b = hash[1];
    int c = hash[2];
    int d = hash[3];
    int e = hash[4];
    int f = hash[5];
    int g = hash[6];
    int h = hash[7];
    for (int i = 0; i < 64; i++) {
      final int s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final int choice = (e & f) ^ ((~e & 0xffffffff) & g);
      final int temp1 = (h + s1 + choice + _k[i] + w[i]) & 0xffffffff;
      final int s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final int majority = (a & b) ^ (a & c) ^ (b & c);
      final int temp2 = (s0 + majority) & 0xffffffff;
      h = g;
      g = f;
      f = e;
      e = (d + temp1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) & 0xffffffff;
    }
    hash[0] = (hash[0] + a) & 0xffffffff;
    hash[1] = (hash[1] + b) & 0xffffffff;
    hash[2] = (hash[2] + c) & 0xffffffff;
    hash[3] = (hash[3] + d) & 0xffffffff;
    hash[4] = (hash[4] + e) & 0xffffffff;
    hash[5] = (hash[5] + f) & 0xffffffff;
    hash[6] = (hash[6] + g) & 0xffffffff;
    hash[7] = (hash[7] + h) & 0xffffffff;
  }
  return <int>[
    for (final int word in hash)
      for (int i = 3; i >= 0; i--) (word >> (8 * i)) & 0xff,
  ];
}

/// Lowercase hex encoding of [bytes].
String hexEncode(List<int> bytes) {
  return bytes.map((int byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

/// HMAC-SHA256 of [message] under [secret], lowercase hex — the exact
/// shape the server-time function emits as `signature`.
String hmacSha256Hex(String secret, String message) {
  List<int> key = utf8.encode(secret);
  if (key.length > 64) {
    key = sha256Bytes(key);
  }
  final List<int> innerPad = List<int>.filled(64, 0x36);
  final List<int> outerPad = List<int>.filled(64, 0x5c);
  for (int i = 0; i < key.length; i++) {
    innerPad[i] ^= key[i];
    outerPad[i] ^= key[i];
  }
  final List<int> inner = sha256Bytes(<int>[...innerPad, ...utf8.encode(message)]);
  return hexEncode(sha256Bytes(<int>[...outerPad, ...inner]));
}

/// Constant-time comparison of two hex signatures.
bool signaturesMatch(String expectedHex, String actualHex) {
  if (expectedHex.length != actualHex.length) {
    return false;
  }
  int diff = 0;
  for (int i = 0; i < expectedHex.length; i++) {
    diff |= expectedHex.codeUnitAt(i) ^ actualHex.codeUnitAt(i);
  }
  return diff == 0;
}
