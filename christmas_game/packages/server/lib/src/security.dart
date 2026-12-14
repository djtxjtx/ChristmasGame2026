/// 비밀번호·입력값 검증 도우미 (Python app/security.py 를 그대로 옮김).
///
/// - 비밀번호 해시: `pbkdf2$<반복수>$<salt hex 문자열>$<dk hex>` (PBKDF2-HMAC-SHA256, 기본 120000회).
///   salt 는 hex '문자열' 자체를 UTF-8 바이트로 쓴다(hex 디코드하지 않음) — Python 과 같은 해시가 나온다.
///   확인할 때는 저장된 반복수를 읽어 쓴다.
/// - 학생 비밀번호 사본: Fernet(cryptography.fernet) — 키는 데이터 폴더의 pin.key (Python 과 같은 파일).
///   Python 이 만든 토큰을 Dart 가 풀 수 있고, 그 반대도 된다.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cg_core/cg_core.dart' as core;
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:pointycastle/export.dart' as pc;

import 'clock.dart';
import 'config.dart';

final Random _rng = Random.secure();

bool validName(String? name) => core.validName(name);
bool validPin(String? pin) => core.validPin(pin);

Uint8List randomBytes(int n) => Uint8List.fromList(List<int>.generate(n, (_) => _rng.nextInt(256)));

/// Python secrets.token_hex(n)
String tokenHex(int n) => randomBytes(n).map((b) => b.toRadixString(16).padLeft(2, '0')).join();

/// Python secrets.token_urlsafe(n) (패딩 없음)
String tokenUrlsafe(int n) => base64Url.encode(randomBytes(n)).replaceAll('=', '');

/// Python secrets.randbelow(n)
int randBelow(int n) => _rng.nextInt(n);

/// Python secrets.choice(seq)
String choice(String seq) => seq[_rng.nextInt(seq.length)];

// ---------------------------------------------------------------- PBKDF2-HMAC-SHA256 (빠른 구현)

const List<int> _k = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, //
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];
const List<int> _iv = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];

final Uint32List _w = Uint32List(64);

/// SHA-256 압축 함수: [state] 에서 시작해 16워드 블록 [block] 을 처리한 결과를 [out] 에 쓴다.
void _compress(List<int> state, Uint32List block, Uint32List out) {
  final w = _w;
  for (var t = 0; t < 16; t++) {
    w[t] = block[t];
  }
  for (var t = 16; t < 64; t++) {
    final x = w[t - 15], y = w[t - 2];
    final s0 = ((x >> 7) | (x << 25)) ^ ((x >> 18) | (x << 14)) ^ (x >> 3);
    final s1 = ((y >> 17) | (y << 15)) ^ ((y >> 19) | (y << 13)) ^ (y >> 10);
    w[t] = (w[t - 16] + s0 + w[t - 7] + s1) & 0xffffffff;
  }
  var a = state[0], b = state[1], c = state[2], d = state[3];
  var e = state[4], f = state[5], g = state[6], h = state[7];
  for (var t = 0; t < 64; t++) {
    final s1 = (((e >> 6) | (e << 26)) ^ ((e >> 11) | (e << 21)) ^ ((e >> 25) | (e << 7))) & 0xffffffff;
    final ch = (e & f) ^ ((~e) & g);
    final t1 = (h + s1 + (ch & 0xffffffff) + _k[t] + w[t]) & 0xffffffff;
    final s0 = (((a >> 2) | (a << 30)) ^ ((a >> 13) | (a << 19)) ^ ((a >> 22) | (a << 10))) & 0xffffffff;
    final maj = (a & b) ^ (a & c) ^ (b & c);
    final t2 = (s0 + maj) & 0xffffffff;
    h = g;
    g = f;
    f = e;
    e = (d + t1) & 0xffffffff;
    d = c;
    c = b;
    b = a;
    a = (t1 + t2) & 0xffffffff;
  }
  out[0] = (state[0] + a) & 0xffffffff;
  out[1] = (state[1] + b) & 0xffffffff;
  out[2] = (state[2] + c) & 0xffffffff;
  out[3] = (state[3] + d) & 0xffffffff;
  out[4] = (state[4] + e) & 0xffffffff;
  out[5] = (state[5] + f) & 0xffffffff;
  out[6] = (state[6] + g) & 0xffffffff;
  out[7] = (state[7] + h) & 0xffffffff;
}

Uint32List _padBlock(List<int> key, int xor) {
  final b = Uint32List(16);
  for (var i = 0; i < 16; i++) {
    var v = 0;
    for (var j = 0; j < 4; j++) {
      final idx = i * 4 + j;
      v = (v << 8) | ((idx < key.length ? key[idx] : 0) ^ xor);
    }
    b[i] = v;
  }
  return b;
}

/// PBKDF2-HMAC-SHA256 (dkLen ≤ 32 바이트 * 블록 수). Python hashlib.pbkdf2_hmac('sha256', ...) 과 같다.
Uint8List pbkdf2Sha256(List<int> password, List<int> salt, int iterations, [int dkLen = 32]) {
  var key = password;
  if (key.length > 64) key = sha256.convert(key).bytes;
  final inner = Uint32List(8), outer = Uint32List(8);
  _compress(_iv, _padBlock(key, 0x36), inner);
  _compress(_iv, _padBlock(key, 0x5c), outer);
  final hmac = Hmac(sha256, password);
  final out = BytesBuilder();
  final blocks = (dkLen + 31) ~/ 32;
  final blk = Uint32List(16);
  final tmp = Uint32List(8);
  final u = Uint32List(8);
  final acc = Uint32List(8);
  for (var bi = 1; bi <= blocks; bi++) {
    final first = hmac.convert([...salt, (bi >> 24) & 0xff, (bi >> 16) & 0xff, (bi >> 8) & 0xff, bi & 0xff]).bytes;
    for (var i = 0; i < 8; i++) {
      u[i] = (first[i * 4] << 24) | (first[i * 4 + 1] << 16) | (first[i * 4 + 2] << 8) | first[i * 4 + 3];
      acc[i] = u[i];
    }
    for (var it = 1; it < iterations; it++) {
      // inner: H(K^ipad || U) — 32바이트 메시지 + 패딩, 총 길이 (64+32)*8 비트
      for (var i = 0; i < 8; i++) {
        blk[i] = u[i];
      }
      blk[8] = 0x80000000;
      for (var i = 9; i < 15; i++) {
        blk[i] = 0;
      }
      blk[15] = (64 + 32) * 8;
      _compress(inner, blk, tmp);
      for (var i = 0; i < 8; i++) {
        blk[i] = tmp[i];
      }
      _compress(outer, blk, u);
      for (var i = 0; i < 8; i++) {
        acc[i] ^= u[i];
      }
    }
    for (var i = 0; i < 8; i++) {
      out.add([(acc[i] >> 24) & 0xff, (acc[i] >> 16) & 0xff, (acc[i] >> 8) & 0xff, acc[i] & 0xff]);
    }
  }
  return Uint8List.fromList(out.toBytes().sublist(0, dkLen));
}

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

/// hash_secret(secret, iterations=120000)
String hashSecret(String secret, [int iterations = 120000]) {
  final salt = tokenHex(16);
  final dk = pbkdf2Sha256(utf8.encode(secret), utf8.encode(salt), iterations);
  return 'pbkdf2\$$iterations\$$salt\$${_hex(dk)}';
}

/// [hashSecret] 을 별도 isolate 에서 계산 (요청 처리 isolate 를 막지 않게 — 동시 가입·로그인 부하 대비).
Future<String> hashSecretAsync(String secret, [int iterations = 120000]) =>
    Isolate.run(() => hashSecret(secret, iterations));

/// [checkSecret] 을 별도 isolate 에서 계산.
Future<bool> checkSecretAsync(String secret, String? stored) => Isolate.run(() => checkSecret(secret, stored));

/// 상수 시간 비교.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var r = 0;
  for (var i = 0; i < a.length; i++) {
    r |= a[i] ^ b[i];
  }
  return r == 0;
}

/// check_secret(secret, stored)
bool checkSecret(String secret, String? stored) {
  if (stored == null) return false;
  final parts = stored.split(r'$');
  if (parts.length != 4) return false;
  final it = int.tryParse(parts[1].trim());
  if (it == null || it < 1) return false;
  final dk = pbkdf2Sha256(utf8.encode(secret), utf8.encode(parts[2]), it);
  return constantTimeEquals(utf8.encode(_hex(dk)), utf8.encode(parts[3]));
}

// ---------------------------------------------------------------- Fernet

class InvalidToken implements Exception {
  @override
  String toString() => 'InvalidToken';
}

/// cryptography.fernet.Fernet 과 호환되는 구현 (AES-128-CBC + PKCS7, HMAC-SHA256, URL-safe base64, 버전 0x80).
class Fernet {
  final Uint8List signingKey;
  final Uint8List encryptionKey;
  static const int maxClockSkew = 60;

  Fernet._(this.signingKey, this.encryptionKey);

  factory Fernet(String key) {
    final raw = base64Url.decode(base64Url.normalize(key.trim()));
    if (raw.length != 32) throw ArgumentError('Fernet key must be 32 url-safe base64-encoded bytes.');
    return Fernet._(Uint8List.fromList(raw.sublist(0, 16)), Uint8List.fromList(raw.sublist(16)));
  }

  static String generateKey() => base64Url.encode(randomBytes(32));

  String encrypt(List<int> data, {int? time, Uint8List? iv}) {
    final ts = time ?? wallNow().floor();
    final ivb = iv ?? randomBytes(16);
    final cipher = pc.PaddedBlockCipherImpl(pc.PKCS7Padding(), pc.CBCBlockCipher(pc.AESEngine()))
      ..init(true, pc.PaddedBlockCipherParameters(pc.ParametersWithIV(pc.KeyParameter(encryptionKey), ivb), null));
    final ct = cipher.process(Uint8List.fromList(data));
    final b = BytesBuilder()
      ..addByte(0x80)
      ..add(_u64(ts))
      ..add(ivb)
      ..add(ct);
    final basic = b.toBytes();
    final mac = Hmac(sha256, signingKey).convert(basic).bytes;
    return base64Url.encode([...basic, ...mac]);
  }

  Uint8List decrypt(String token, {int? ttl}) {
    Uint8List data;
    try {
      data = base64Url.decode(base64Url.normalize(token.trim()));
    } catch (_) {
      throw InvalidToken();
    }
    if (data.length < 1 + 8 + 16 + 32 || data[0] != 0x80) throw InvalidToken();
    final ts = _readU64(data, 1);
    final current = wallNow().floor();
    if (ttl != null && ts + ttl < current) throw InvalidToken();
    if (current + maxClockSkew < ts) throw InvalidToken();
    final body = data.sublist(0, data.length - 32);
    final mac = data.sublist(data.length - 32);
    final expect = Hmac(sha256, signingKey).convert(body).bytes;
    if (!constantTimeEquals(mac, expect)) throw InvalidToken();
    final iv = data.sublist(9, 25);
    final ct = data.sublist(25, data.length - 32);
    if (ct.isEmpty || ct.length % 16 != 0) throw InvalidToken();
    try {
      final cipher = pc.PaddedBlockCipherImpl(pc.PKCS7Padding(), pc.CBCBlockCipher(pc.AESEngine()))
        ..init(false, pc.PaddedBlockCipherParameters(pc.ParametersWithIV(pc.KeyParameter(encryptionKey), iv), null));
      return cipher.process(Uint8List.fromList(ct));
    } catch (_) {
      throw InvalidToken();
    }
  }

  static List<int> _u64(int v) => [for (var i = 7; i >= 0; i--) (v >> (8 * i)) & 0xff];
  static int _readU64(List<int> b, int off) {
    var v = 0;
    for (var i = 0; i < 8; i++) {
      v = (v << 8) | b[off + i];
    }
    return v;
  }
}

Fernet? _fernet;

Fernet _fernetObj() {
  if (_fernet == null) {
    final path = p.join(dataDir(), 'pin.key');
    final f = File(path);
    if (!f.existsSync()) f.writeAsStringSync(Fernet.generateKey());
    _fernet = Fernet(f.readAsStringSync().trim());
  }
  return _fernet!;
}

void resetKeyCache() => _fernet = null;

String encPin(String pin) => _fernetObj().encrypt(utf8.encode(pin));

String? decPin(String? token) {
  if (token == null || token.isEmpty) return null;
  try {
    return utf8.decode(_fernetObj().decrypt(token));
  } on InvalidToken {
    return null;
  } on FormatException {
    return null;
  }
}

/// is_local(addr): 루프백 주소인지 (IPv4 127.0.0.0/8, IPv6 ::1, IPv4-mapped 루프백).
bool isLocal(String addr) {
  final a = InternetAddress.tryParse(addr);
  if (a == null) return false;
  if (a.isLoopback) return true;
  if (a.type == InternetAddressType.IPv6) {
    final raw = a.rawAddress;
    final mapped = raw.sublist(0, 10).every((x) => x == 0) && raw[10] == 0xff && raw[11] == 0xff;
    if (mapped) return raw[12] == 127;
  }
  return false;
}
