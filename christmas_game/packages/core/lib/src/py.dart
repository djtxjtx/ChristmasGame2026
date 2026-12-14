/// Python 의미(semantics) 도우미.
///
/// 레거시 Python 서버와 같은 결과를 내기 위해 Python 의 내장 동작을 그대로 흉내 낸다.
/// - [truthy]        : Python 의 참/거짓 판정 (`if x:`)
/// - [pyRound]       : `round(x)` — 정확히 .5 이면 짝수 쪽(banker's rounding)
/// - [pyRoundTo]     : `round(x, n)` — 정확한 십진 반올림(동률이면 짝수)
/// - [pyInt]/[pyFloat]: `int(x)` / `float(x)` — 실패 시 Python 과 같은 문구의 [PyValueError]/[PyTypeError]
/// - [pyStr]/[pyRepr]: `str(x)` / `repr(x)`
/// - [pyDumps]       : `json.dumps(x, ensure_ascii=False)` 와 같은 모양의 JSON 문자열
/// - [pyLeft]/[pyLen]: 코드 포인트 기준 자르기·길이 (`s[:n]`, `len(s)`)
///
/// 순수 Dart (dart:io 없음) — 서버와 Flutter 웹 모두에서 쓸 수 있다.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Python `ValueError` 에 해당. [message] 는 Python 의 `str(e)` 와 같은 문구.
class PyValueError implements Exception {
  final String message;
  PyValueError(this.message);
  @override
  String toString() => message;
}

/// Python `TypeError` 에 해당.
class PyTypeError implements Exception {
  final String message;
  PyTypeError(this.message);
  @override
  String toString() => message;
}

/// RPC/JSON 에서 Python tuple 로 돌려줄 값 표시용.
class PyTuple {
  final List<Object?> items;
  const PyTuple(this.items);
  Object? operator [](int i) => items[i];
  int get length => items.length;
}

/// Python 의 bool(x).
bool truthy(Object? v) {
  if (v == null) return false;
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v.isNotEmpty;
  if (v is Iterable) return v.isNotEmpty;
  if (v is Map) return v.isNotEmpty;
  if (v is PyTuple) return v.items.isNotEmpty;
  return true;
}

/// `a or b`
Object? pyOr(Object? a, Object? b) => truthy(a) ? a : b;

/// Python type name (TypeError 문구용).
String pyTypeName(Object? v) {
  if (v == null) return 'NoneType';
  if (v is bool) return 'bool';
  if (v is int) return 'int';
  if (v is double) return 'float';
  if (v is String) return 'str';
  if (v is List) return 'list';
  if (v is Map) return 'dict';
  if (v is PyTuple) return 'tuple';
  return v.runtimeType.toString();
}

/// Python 의 `round(x)` (정수 반환, 동률이면 짝수).
int pyRound(num x) {
  if (x is int) return x;
  final d = x.toDouble();
  if (d.isNaN) throw PyValueError('cannot convert float NaN to integer');
  if (d.isInfinite) throw PyValueError('cannot convert float infinity to integer');
  final f = d.floorToDouble();
  final diff = d - f;
  double r;
  if (diff > 0.5) {
    r = f + 1;
  } else if (diff < 0.5) {
    r = f;
  } else {
    r = (f % 2 == 0) ? f : f + 1;
  }
  return r.toInt();
}

/// double 을 정확한 유리수 (sign, mantissa, exp2) 로 분해: |v| = mant * 2^exp2.
(int, BigInt, int) _decompose(double v) {
  final bd = ByteData(8)..setFloat64(0, v, Endian.big);
  final hi = bd.getUint32(0, Endian.big);
  final lo = bd.getUint32(4, Endian.big);
  final sign = (hi >> 31) & 1;
  final expBits = (hi >> 20) & 0x7ff;
  var mant = (BigInt.from(hi & 0xfffff) << 32) | BigInt.from(lo);
  int e;
  if (expBits == 0) {
    e = -1074;
  } else {
    mant = mant | (BigInt.one << 52);
    e = expBits - 1075;
  }
  return (sign == 1 ? -1 : 1, mant, e);
}

/// Python 의 `round(x, ndigits)` (ndigits >= 0). 정확한 십진 반올림 후 가장 가까운 double.
double pyRoundTo(num x, int ndigits) {
  final v = x.toDouble();
  if (!v.isFinite || v == 0) return v;
  final (sign, mant, e) = _decompose(v);
  if (e >= 0) return v; // 정수 → 그대로
  final pow10 = BigInt.from(10).pow(ndigits);
  final n = mant * pow10;
  final d = BigInt.one << (-e);
  var q = n ~/ d;
  final r = n - q * d;
  final twice = r * BigInt.two;
  if (twice > d || (twice == d && q.isOdd)) q += BigInt.one;
  final s = '${sign < 0 ? '-' : ''}${q}e-$ndigits';
  final out = double.parse(s);
  return out == 0 && sign < 0 ? -0.0 : out;
}

String _strip(String s) => s.trim();

/// Python `int(x)`.
int pyInt(Object? v) {
  if (v is bool) return v ? 1 : 0;
  if (v is int) return v;
  if (v is double) {
    if (v.isNaN) throw PyValueError('cannot convert float NaN to integer');
    if (v.isInfinite) throw PyValueError('cannot convert float infinity to integer');
    return v.truncate();
  }
  if (v is String) {
    var s = _strip(v);
    final ok = RegExp(r'^[+-]?[0-9](_?[0-9])*$').hasMatch(s);
    if (!ok) throw PyValueError("invalid literal for int() with base 10: ${pyRepr(v)}");
    s = s.replaceAll('_', '');
    return int.parse(s);
  }
  throw PyTypeError("int() argument must be a string, a bytes-like object or a real number, not '${pyTypeName(v)}'");
}

/// Python `float(x)`.
double pyFloat(Object? v) {
  if (v is bool) return v ? 1.0 : 0.0;
  if (v is num) return v.toDouble();
  if (v is String) {
    final s = _strip(v).toLowerCase();
    if (RegExp(r'^[+-]?(inf|infinity)$').hasMatch(s)) {
      return s.startsWith('-') ? double.negativeInfinity : double.infinity;
    }
    if (RegExp(r'^[+-]?nan$').hasMatch(s)) return double.nan;
    final ok = RegExp(r'^[+-]?(([0-9](_?[0-9])*)(\.([0-9](_?[0-9])*)?)?|\.[0-9](_?[0-9])*)(e[+-]?[0-9](_?[0-9])*)?$').hasMatch(s);
    if (!ok || s.isEmpty) throw PyValueError('could not convert string to float: ${pyRepr(v)}');
    return double.parse(s.replaceAll('_', ''));
  }
  throw PyTypeError("float() argument must be a string or a real number, not '${pyTypeName(v)}'");
}

/// Python 의 float repr (예: 1.0, 0.1, 1e-05, 1e+16).
String pyFloatRepr(double d) {
  if (d.isNaN) return 'nan';
  if (d.isInfinite) return d > 0 ? 'inf' : '-inf';
  if (d == 0) return (1 / d) < 0 ? '-0.0' : '0.0';
  final ex = d.abs().toStringAsExponential(); // 가장 짧은 자릿수
  final m = RegExp(r'^([0-9])(?:\.([0-9]+))?e([+-][0-9]+)$').firstMatch(ex)!;
  final digits = m.group(1)! + (m.group(2) ?? '');
  final exp = int.parse(m.group(3)!);
  final sign = d < 0 ? '-' : '';
  if (exp >= -4 && exp < 16) {
    // 고정 소수점
    String s;
    if (exp >= 0) {
      if (digits.length <= exp + 1) {
        s = '${digits.padRight(exp + 1, '0')}.0';
      } else {
        s = '${digits.substring(0, exp + 1)}.${digits.substring(exp + 1)}';
      }
    } else {
      s = '0.${'0' * (-exp - 1)}$digits';
    }
    return sign + s;
  }
  final mant = digits.length == 1 ? digits : '${digits[0]}.${digits.substring(1)}';
  final es = exp < 0 ? '-' : '+';
  final ea = exp.abs().toString().padLeft(2, '0');
  return '$sign${mant}e$es$ea';
}

/// Python `repr(x)` (문자열·숫자·리스트·dict 정도).
String pyRepr(Object? v) {
  if (v is String) {
    final useDouble = v.contains("'") && !v.contains('"');
    final q = useDouble ? '"' : "'";
    final sb = StringBuffer(q);
    for (final r in v.runes) {
      if (r == 0x5c) {
        sb.write(r'\\');
      } else if (r == 0x0a) {
        sb.write(r'\n');
      } else if (r == 0x0d) {
        sb.write(r'\r');
      } else if (r == 0x09) {
        sb.write(r'\t');
      } else if (r < 0x20 || r == 0x7f) {
        sb.write('\\x${r.toRadixString(16).padLeft(2, '0')}');
      } else if (String.fromCharCode(r) == q) {
        sb.write('\\$q');
      } else {
        sb.writeCharCode(r);
      }
    }
    sb.write(q);
    return sb.toString();
  }
  return pyStr(v);
}

/// Python `str(x)`.
String pyStr(Object? v) {
  if (v == null) return 'None';
  if (v is String) return v;
  if (v is bool) return v ? 'True' : 'False';
  if (v is int) return v.toString();
  if (v is double) return pyFloatRepr(v);
  if (v is PyTuple) {
    if (v.items.length == 1) return '(${pyRepr(v.items[0])},)';
    return '(${v.items.map(pyRepr).join(', ')})';
  }
  if (v is List) return '[${v.map(pyRepr).join(', ')}]';
  if (v is Map) return '{${v.entries.map((e) => '${pyRepr(e.key)}: ${pyRepr(e.value)}').join(', ')}}';
  return v.toString();
}

/// Python `len(s)` (코드 포인트 수).
int pyLen(String s) => s.runes.length;

/// Python `s[:n]` (코드 포인트 기준).
String pyLeft(String s, int n) {
  if (n <= 0) return '';
  if (s.length <= n) return s; // UTF-16 길이 ≤ n 이면 코드 포인트도 ≤ n
  final r = s.runes;
  if (r.length <= n) return s;
  return String.fromCharCodes(r.take(n));
}

/// Python `max(a, b)` (같으면 앞의 값 — 타입 유지).
num pyMax(num a, num b) => b > a ? b : a;

/// Python `min(a, b)`.
num pyMin(num a, num b) => b < a ? b : a;

/// `"".join(ch for ch in s if ch >= " ")` — 제어 문자 제거.
String dropControl(String s) => String.fromCharCodes(s.runes.where((r) => r >= 0x20));

/// Python `s.split()` (공백 기준, 빈 조각 없음).
List<String> pySplitWs(String s) => s.split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();

/// Python `str.isdigit()` (ASCII 숫자만 쓰는 용도로 충분).
bool pyIsDigit(String s) => s.isNotEmpty && RegExp(r'^[0-9]+$').hasMatch(s);

/// Python `json.dumps(v, ensure_ascii=False)` 와 같은 문자열.
///
/// [compact] = true 이면 (",", ":") 구분자(Flask jsonify 출력 형식), 아니면 Python 기본 (", ", ": ").
/// [sortKeys] = true 이면 dict 키를 정렬(Flask jsonify 기본값). [indent] 를 주면 들여쓰기.
String pyDumps(Object? v, {bool compact = false, bool sortKeys = false, int? indent}) {
  final sb = StringBuffer();
  _dump(sb, v, compact, sortKeys, indent, 0);
  return sb.toString();
}

void _dumpStr(StringBuffer sb, String s) {
  sb.write('"');
  for (final cu in s.codeUnits) {
    switch (cu) {
      case 0x22:
        sb.write(r'\"');
      case 0x5c:
        sb.write(r'\\');
      case 0x0a:
        sb.write(r'\n');
      case 0x0d:
        sb.write(r'\r');
      case 0x09:
        sb.write(r'\t');
      case 0x08:
        sb.write(r'\b');
      case 0x0c:
        sb.write(r'\f');
      default:
        if (cu < 0x20) {
          sb.write('\\u${cu.toRadixString(16).padLeft(4, '0')}');
        } else {
          sb.writeCharCode(cu);
        }
    }
  }
  sb.write('"');
}

String _keyStr(Object? k) {
  if (k is String) return k;
  if (k == null) return 'null';
  if (k is bool) return k ? 'true' : 'false';
  if (k is double) return pyFloatRepr(k);
  return k.toString();
}

void _dump(StringBuffer sb, Object? v, bool compact, bool sortKeys, int? indent, int level) {
  final itemSep = indent != null ? ',' : (compact ? ',' : ', ');
  final keySep = compact && indent == null ? ':' : ': ';
  String nl(int lvl) => indent == null ? '' : '\n${' ' * (indent * lvl)}';
  if (v == null) {
    sb.write('null');
  } else if (v is bool) {
    sb.write(v ? 'true' : 'false');
  } else if (v is int) {
    sb.write(v);
  } else if (v is double) {
    if (v.isNaN) {
      sb.write('NaN');
    } else if (v.isInfinite) {
      sb.write(v > 0 ? 'Infinity' : '-Infinity');
    } else {
      sb.write(pyFloatRepr(v));
    }
  } else if (v is String) {
    _dumpStr(sb, v);
  } else if (v is PyTuple) {
    _dump(sb, v.items, compact, sortKeys, indent, level);
  } else if (v is Iterable) {
    final list = v.toList();
    if (list.isEmpty) {
      sb.write('[]');
      return;
    }
    sb.write('[');
    for (var i = 0; i < list.length; i++) {
      if (i > 0) sb.write(itemSep);
      sb.write(nl(level + 1));
      _dump(sb, list[i], compact, sortKeys, indent, level + 1);
    }
    sb.write(nl(level));
    sb.write(']');
  } else if (v is Map) {
    if (v.isEmpty) {
      sb.write('{}');
      return;
    }
    var entries = v.entries.map((e) => MapEntry(_keyStr(e.key), e.value)).toList();
    if (sortKeys) entries.sort((a, b) => a.key.compareTo(b.key));
    sb.write('{');
    for (var i = 0; i < entries.length; i++) {
      if (i > 0) sb.write(itemSep);
      sb.write(nl(level + 1));
      _dumpStr(sb, entries[i].key);
      sb.write(keySep);
      _dump(sb, entries[i].value, compact, sortKeys, indent, level + 1);
    }
    sb.write(nl(level));
    sb.write('}');
  } else {
    throw PyTypeError('Object of type ${v.runtimeType} is not JSON serializable');
  }
}

/// Python `json.loads` — 실패하면 [FormatException].
Object? pyLoads(String s) => jsonDecode(s);

/// html.escape(s, quote=True)
String htmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#x27;');
