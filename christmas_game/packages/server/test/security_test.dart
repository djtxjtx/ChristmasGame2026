// 보안 단위 테스트: PBKDF2 해시 형식, 상수 시간 비교, Fernet(PIN 보관 암호).
// 'Python 교차 확인' 그룹은 python3 + cryptography 가 있을 때만 돈다(없으면 건너뜀 표시):
//   Python 으로 만든 해시·토큰을 Dart 가 풀고, Dart 로 만든 것을 Python 이 푼다.
import 'dart:convert';
import 'dart:io';

import 'package:cg_server/src/security.dart';
import 'package:test/test.dart';

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

bool _pythonReady() {
  try {
    final r = Process.runSync('python3', ['-c', 'import cryptography']);
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}

String _py(String code, [List<String> args = const []]) {
  final r = Process.runSync('python3', ['-c', code, ...args]);
  if (r.exitCode != 0) throw StateError('python 실패: ${r.stderr}');
  return (r.stdout as String).trim();
}

void main() {
  group('pbkdf2', () {
    test('RFC 6070 계열 PBKDF2-HMAC-SHA256 벡터', () {
      // password="password", salt="salt", c=1, dkLen=32
      expect(_hex(pbkdf2Sha256(utf8.encode('password'), utf8.encode('salt'), 1)),
          '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b');
      expect(_hex(pbkdf2Sha256(utf8.encode('password'), utf8.encode('salt'), 4096)),
          'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a');
    });

    test('hash_secret 형식과 확인', () {
      final h = hashSecret('teacher123', 1000);
      expect(RegExp(r'^pbkdf2\$1000\$[0-9a-f]{32}\$[0-9a-f]{64}$').hasMatch(h), isTrue);
      expect(checkSecret('teacher123', h), isTrue);
      expect(checkSecret('teacher124', h), isFalse);
      expect(checkSecret('x', null), isFalse);
      expect(checkSecret('x', 'garbage'), isFalse);
    });

    test('상수 시간 비교', () {
      expect(constantTimeEquals(utf8.encode('abc'), utf8.encode('abc')), isTrue);
      expect(constantTimeEquals(utf8.encode('abc'), utf8.encode('abd')), isFalse);
      expect(constantTimeEquals(utf8.encode('abc'), utf8.encode('abcd')), isFalse);
    });
  });

  group('Fernet', () {
    test('왕복과 변조 거부', () {
      final key = Fernet.generateKey();
      final f = Fernet(key);
      final tok = f.encrypt(utf8.encode('1234'));
      expect(utf8.decode(f.decrypt(tok)), '1234');
      final bad = tok.substring(0, tok.length - 4) + (tok.endsWith('AAAA') ? 'BBBB' : 'AAAA');
      expect(() => f.decrypt(bad), throwsA(isA<InvalidToken>()));
      expect(() => Fernet(Fernet.generateKey()).decrypt(tok), throwsA(isA<InvalidToken>()));
    });

    test('고정 IV·시각 → 알려진 토큰 (cryptography 사양 예제)', () {
      // https://github.com/fernet/spec generate.json
      final f = Fernet('cw_0x689RpI-jtRR7oE8h_eQsKImvJapLeSbXpwF4e4=');
      final tok = f.encrypt(utf8.encode('hello'),
          time: 499162800, iv: base64.decode('AAECAwQFBgcICQoLDA0ODw=='));
      expect(tok, 'gAAAAAAdwJ6wAAECAwQFBgcICQoLDA0ODy021cpGVWKZ_eEwCGM4BLLF_5CV9dOPmrhuVUPgJobwOz7JcbmrR64jVmpU4IwqDA==');
    });
  });

  group('Python 교차 확인', () {
    final ready = _pythonReady();

    test('Python 해시 → Dart 확인, Dart 해시 → Python 확인', () {
      final pyHash = _py(r'''
import hashlib, secrets, sys
s = secrets.token_hex(16)
print("pbkdf2$%d$%s$%s" % (2000, s, hashlib.pbkdf2_hmac("sha256", b"5678", s.encode(), 2000).hex()))''');
      expect(checkSecret('5678', pyHash), isTrue);
      final dartHash = hashSecret('9012', 2000);
      final ok = _py(r'''
import hashlib, hmac, sys
_, it, salt, dk = sys.argv[1].split("$")
print(hmac.compare_digest(hashlib.pbkdf2_hmac("sha256", b"9012", salt.encode(), int(it)).hex(), dk))''', [dartHash]);
      expect(ok, 'True');
    }, skip: ready ? false : 'python3/cryptography 없음');

    test('Python Fernet → Dart, Dart Fernet → Python', () {
      final key = Fernet.generateKey();
      final pyTok = _py('from cryptography.fernet import Fernet; import sys; print(Fernet(sys.argv[1].encode()).encrypt(b"4321").decode())', [key]);
      expect(utf8.decode(Fernet(key).decrypt(pyTok)), '4321');
      final dartTok = Fernet(key).encrypt(utf8.encode('8765'));
      final back = _py('from cryptography.fernet import Fernet; import sys; print(Fernet(sys.argv[1].encode()).decrypt(sys.argv[2].encode()).decode())', [key, dartTok]);
      expect(back, '8765');
    }, skip: ready ? false : 'python3/cryptography 없음');
  });
}
