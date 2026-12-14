/// 마법의 암호 해독 — 규칙·문제 만들기·점수 (legacy games/code_breaker/game.js 를 한 줄씩 옮김, 화면 없음).
///
/// 난수는 legacy 와 같은 순서로 [rnd] 에서 뽑는다 → 같은 난수 열이면 같은 문제·같은 결과 (동등성 테스트).
/// 시간은 [now] (= ctx.elapsed, 일시정지 동안 멈춤), 지연 실행은 [tick] 의 dt 로만 줄어든다 (legacy jobs).
library;

import 'dart:convert';

import 'questions_data.dart';
import 'rng.dart';

class CbQuestion {
  CbQuestion({required this.type, required this.title, required this.q, required this.lines, this.calc, this.hint});
  String type; // 'choice' | 'number' | 'text'
  final String title;
  final String q;
  final List<String> lines;
  final String? calc;
  String? hint;

  /// choice: 정답 보기 번호(int) · number: 정답 숫자(String) · text: 맞는 답 목록(`List<String>`, norm 한 것)
  Object? answer;
  List<String>? choices;

  Map<String, Object?> toJson() => {'type': type, 'answer': answer, 'calc': calc};
}

/// legacy norm(): NFC · 앞뒤 공백 제거 · 모든 공백 제거 · 소문자.
String cbNorm(String? s) => hangulNfc(s ?? '').trim().replaceAll(RegExp(r'\s+'), '').toLowerCase();

/// 한글 첫가끝(U+1100 조합형 자모) 을 완성형 음절로 합친다 (NFC 중 한글 부분, 유니코드 표준의 산술 조합).
/// 답은 모두 한글·숫자라서 이것으로 legacy `normalize('NFC')` 와 같은 결과가 된다.
String hangulNfc(String s) {
  final cps = s.runes.toList();
  final out = <int>[];
  for (var i = 0; i < cps.length; i++) {
    final c = cps[i];
    if (out.isNotEmpty) {
      final last = out.last;
      // L + V → LV
      if (last >= 0x1100 && last < 0x1113 && c >= 0x1161 && c < 0x1176) {
        out[out.length - 1] = 0xAC00 + ((last - 0x1100) * 21 + (c - 0x1161)) * 28;
        continue;
      }
      // LV + T → LVT
      if (last >= 0xAC00 && last <= 0xD7A3 && (last - 0xAC00) % 28 == 0 && c > 0x11A7 && c < 0x11C3) {
        out[out.length - 1] = last + (c - 0x11A7);
        continue;
      }
    }
    out.add(c);
  }
  return String.fromCharCodes(out);
}

int _clampInt(Object? v, int lo, int hi, int d) {
  int? n;
  if (v is num) {
    n = v.isFinite ? v.truncate() : null;
  } else if (v is String) {
    n = int.tryParse(RegExp(r'^\s*-?\d+').stringMatch(v)?.trim() ?? '');
  }
  n ??= d;
  return n < lo ? lo : (n > hi ? hi : n);
}

const _sym = ['🎄', '⭐', '🔔', '🎁', '⛄', '🧦', '🍪', '🦌'];
const _words = {
  1: ['눈사람', '선물', '썰매', '장갑', '트리', '양말', '쿠키', '산타'],
  2: ['루돌프', '종소리', '눈송이', '목도리', '눈썰매', '촛불', '고드름'],
  3: ['크리스마스', '눈싸움', '벽난로', '겨울방학', '선물상자'],
  4: ['산타클로스', '크리스마스', '루돌프사슴', '겨울방학', '썰매타기'],
  5: ['산타클로스', '크리스마스트리', '루돌프사슴', '눈사람가족', '겨울방학숙제'],
  6: ['화이트크리스마스', '크리스마스트리', '산타클로스', '루돌프사슴코', '크리스마스캐럴'],
};

/// 문제 은행 (questions.json, "1"~"6").
Map<String, dynamic>? loadBank() {
  try {
    return jsonDecode(kQuestionsJson) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}

class _Job {
  _Job(this.t, this.fn);
  double t;
  final void Function() fn;
}

class CodeBreakerSim {
  CodeBreakerSim({
    required Map<String, dynamic> settings,
    required this.rnd,
    required this.now,
    required int levelNum,
    this.onComplete,
    this.onHud,
    this.onVibrate,
    this.onQuestion,
    this.onJudged,
  }) {
    count = _clampInt(settings['question_count'], 3, 20, 6);
    timeLimit = _clampInt(settings['time_limit'], 60, 600, 180).toDouble();
    final lv = (levelNum >= 1 && levelNum <= 6) ? levelNum : 1;
    level = _clampInt(settings['level'], 1, 6, lv);
    wordChoice = _clampInt(settings['word_choice'], 0, 1, level <= 2 ? 1 : 0) == 1;
  }

  final Rnd rnd;
  final double Function() now;
  final void Function()? onComplete;
  final void Function({int? score, double? time, String? text})? onHud;
  final void Function(int ms)? onVibrate;
  final void Function()? onQuestion;
  final void Function(bool ok, int gained, String shown)? onJudged;

  static const lockSec = 0.5, fbOkSec = 0.9, fbBadSec = 1.6;
  static const basePts = 100, bonusMax = 50, bonusFull = 4, bonusZero = 16;
  static const extraTime = {'choice': 0, 'number': 2, 'text': 6};

  late final int count;
  late final double timeLimit;
  late final int level;
  late final bool wordChoice;

  List<CbQuestion> questions = [];
  int qi = -1;
  CbQuestion? cur;
  double qStart = 0;
  bool locked = true, ended = false, started = false, paused = false;
  int score = 0, correct = 0, answered = 0;
  final List<_Job> _jobs = [];
  String padValue = '';

  /// 피드백 (화면용): null 이면 숨김
  ({bool ok, int gained, String shown})? feedback;

  int _ri(int a, int b) => rndBetween(rnd, a, b);
  List<T> _shuffle<T>(List<T> a) => legacyShuffle(rnd, a);

  // ---------------- 문제 만들기 ----------------
  List<int> _distinct(int n, int lo, int hi) {
    final p = [for (var i = lo; i <= hi; i++) i];
    return _shuffle(p).sublist(0, n);
  }

  String _legend(List<String> s, List<int> d) => [for (var i = 0; i < s.length; i++) '${s[i]}=${d[i]}'].join('  ');

  ({List<String> choices, int answer}) _choicesAround(int ans, int step) {
    final set = <int>[ans];
    final c = [ans + step, ans - step, ans + 1, ans - 1, ans + 2 * step, ans + 2, ans + 3];
    for (var i = 0; i < c.length && set.length < 4; i++) {
      if (c[i] >= 0 && !set.contains(c[i])) set.add(c[i]);
    }
    final ch = _shuffle(set.map((x) => '$x').toList());
    return (choices: ch, answer: ch.indexOf('$ans'));
  }

  CbQuestion _numQ(String title, String q, List<String> lines, Object ans, [String? calc]) =>
      CbQuestion(type: 'number', title: title, q: q, lines: lines, calc: calc)..answer = '$ans';

  CbQuestion genCalc(int l) {
    int a, b, c, d;
    if (l == 1) {
      a = _ri(1, 8);
      b = _ri(1, 10 - a);
      return _numQ('덧셈 암호', '금고 숫자는 두 수를 더한 수예요!', ['$a + $b  =  ?'], a + b, '$a+$b');
    }
    if (l == 2) {
      if (rnd() < 0.5) {
        a = _ri(6, 13);
        b = _ri(2, 20 - a);
        return _numQ('덧셈 암호', '금고 숫자를 계산해요!', ['$a + $b  =  ?'], a + b, '$a+$b');
      }
      a = _ri(11, 20);
      b = _ri(2, a - 1);
      return _numQ('뺄셈 암호', '금고 숫자를 계산해요!', ['$a − $b  =  ?'], a - b, '$a-$b');
    }
    if (l == 3) {
      a = _ri(2, 9);
      b = _ri(2, 9);
      return _numQ('곱셈 암호', '구구단으로 금고 숫자를 구해요!', ['$a × $b  =  ?'], a * b, '$a*$b');
    }
    if (l == 4) {
      a = _ri(2, 9);
      b = _ri(2, 9);
      c = _ri(2, 9);
      final k = _ri(0, 2);
      if (k == 0) return _numQ('계산 순서 암호', '곱셈을 먼저 해요!', ['$a + $b × $c  =  ?'], a + b * c);
      if (k == 1) return _numQ('계산 순서 암호', '괄호 안을 먼저 해요!', ['($a + $b) × $c  =  ?'], (a + b) * c);
      d = a * b;
      c = _ri(1, d - 1);
      return _numQ('계산 순서 암호', '곱셈을 먼저 해요!', ['$a × $b − $c  =  ?'], d - c);
    }
    if (l == 5) {
      a = _ri(3, 12);
      b = _ri(1, 20);
      if (rnd() < 0.5) return _numQ('제곱 암호', '제곱은 같은 수를 두 번 곱해요. (5² = 5 × 5)', ['$a² + $b  =  ?'], a * a + b);
      b = _ri(1, a - 1);
      return _numQ('제곱 암호', '제곱은 같은 수를 두 번 곱해요. (5² = 5 × 5)', ['$a² − $b²  =  ?'], a * a - b * b);
    }
    a = _ri(3, 9);
    b = _ri(3, 9);
    c = _ri(2, 9);
    d = _ri(2, 9);
    final m = _ri(0, 2);
    const t = '세 항 암호', q = '계산 순서를 지켜서 금고 숫자를 구해요!';
    if (m == 0 && a * b > c * d) return _numQ(t, q, ['$a × $b − $c × $d  =  ?'], a * b - c * d);
    if (m == 1) return _numQ(t, q, ['($a + $b) × $c − $d  =  ?'], (a + b) * c - d);
    return _numQ(t, q, ['${a * c} ÷ $c + $b × $d  =  ?'], a + b * d);
  }

  CbQuestion genSymbol(int l) {
    final s = _shuffle(List<String>.of(_sym));
    List<int> d;
    if (l == 1) {
      d = [_ri(1, 5), _ri(1, 5)];
      while (d[1] == d[0]) {
        d[1] = _ri(1, 5);
      }
      final a = _ri(0, 1), b = _ri(0, 1);
      return _numQ(
        '그림 암호',
        '그림을 숫자로 바꿔서 더해요!',
        [_legend(s.sublist(0, 2), d), '${s[a]} + ${s[b]}  =  ?'],
        d[a] + d[b],
        '${d[a]}+${d[b]}',
      );
    }
    if (l == 2) {
      d = _distinct(2, 2, 9);
      var c = _ri(1, 9);
      while (d.contains(c) || c > d[0] + d[1]) {
        c = _ri(1, 9);
      }
      d.add(c);
      return _numQ('그림 암호', '그림을 숫자로 바꿔서 계산해요!', [
        _legend(s.sublist(0, 3), d),
        '${s[0]} + ${s[1]} − ${s[2]}  =  ?',
      ], d[0] + d[1] - d[2]);
    }
    if (l == 3) {
      d = _distinct(2, 2, 9);
      return _numQ('그림 곱셈 암호', '그림을 숫자로 바꿔서 곱해요!', [
        _legend(s.sublist(0, 2), d),
        '${s[0]} × ${s[1]}  =  ?',
      ], d[0] * d[1]);
    }
    if (l == 4) {
      d = _distinct(3, 2, 9);
      return _numQ('그림 계산 암호', '계산 순서를 지켜요! (곱셈 먼저)', [
        _legend(s.sublist(0, 3), d),
        '${s[0]} + ${s[1]} × ${s[2]}  =  ?',
      ], d[0] + d[1] * d[2]);
    }
    d = _distinct(3, 2, 9);
    final q = '식을 보고 ${s[2]} 가 나타내는 숫자를 찾아요!';
    if (l == 5) {
      return _numQ('그림 방정식', q, [
        '${s[0]} + ${s[0]} = ${2 * d[0]}',
        '${s[0]} + ${s[1]} = ${d[0] + d[1]}',
        '${s[1]} + ${s[2]} = ${d[1] + d[2]}',
        '${s[2]}  =  ?',
      ], d[2]);
    }
    return _numQ('그림 방정식', q, [
      '${s[0]} × ${s[0]} = ${d[0] * d[0]}',
      '${s[0]} × ${s[1]} = ${d[0] * d[1]}',
      '${s[1]} + ${s[2]} × ${s[2]} = ${d[1] + d[2] * d[2]}',
      '${s[2]}  =  ?',
    ], d[2]);
  }

  List<int> _shiftDigits(List<int> arr, int k) => [for (final x in arr) ((x + k) % 10 + 10) % 10];

  CbQuestion genCaesar(int l) {
    if (l <= 3) {
      final k = _ri(1, 3);
      final plain = [_ri(0, 9), _ri(0, 9), _ri(0, 9)];
      final cipher = _shiftDigits(plain, k);
      return _numQ('숫자 밀기 암호', '숫자마다 $k씩 더해서 암호를 만들어요. (9 다음은 0이에요)', [
        '원래 숫자: ${plain.join(' ')}',
        '암호: ? ? ?',
      ], cipher.join());
    }
    if (l == 4) {
      final k = _ri(2, 5);
      final plain = [_ri(0, 9), _ri(0, 9), _ri(0, 9)];
      final cipher = _shiftDigits(plain, k);
      return _numQ('거꾸로 암호', '원래 숫자마다 $k씩 더해서 만든 암호예요. (9 다음은 0) 원래 숫자를 찾아요!', [
        '암호: ${cipher.join(' ')}',
        '원래 숫자: ? ? ?',
      ], plain.join());
    }
    final k = _ri(2, 8);
    final ex = [_ri(0, 9), _ri(0, 9)];
    final plain = [_ri(0, 9), _ri(0, 9), _ri(0, 9), _ri(0, 9)];
    final cipher = _shiftDigits(plain, k);
    return _numQ('비밀 규칙 암호', '모든 숫자를 똑같은 수만큼 밀었어요. (9 다음은 0) 예시를 보고 원래 숫자를 구해요!', [
      '예시: ${ex.join(' ')} → ${_shiftDigits(ex, k).join(' ')}',
      '암호: ${cipher.join(' ')}',
      '원래 숫자: ? ? ? ?',
    ], plain.join());
  }

  CbQuestion genPattern(int l) {
    var t = <int>[];
    int a, b, ans;
    if (l == 1) {
      b = _ri(1, 2);
      a = _ri(1, 6);
      for (var i = 0; i < 4; i++) {
        t.add(a + b * i);
      }
      ans = a + b * 4;
      final cc = _choicesAround(ans, b);
      return CbQuestion(type: 'choice', title: '숫자 규칙', q: '규칙을 찾아 ? 에 들어갈 숫자를 골라요!', lines: ['${t.join(', ')}, ?'])
        ..choices = cc.choices
        ..answer = cc.answer;
    }
    if (l == 2) {
      b = _ri(2, 5);
      if (rnd() < 0.5) {
        a = _ri(1, 5);
        for (var i = 0; i < 4; i++) {
          t.add(a + b * i);
        }
        ans = a + b * 4;
      } else {
        a = _ri(4 * b + 1, 4 * b + 6);
        for (var i = 0; i < 4; i++) {
          t.add(a - b * i);
        }
        ans = a - b * 4;
      }
    } else if (l == 3) {
      b = _ri(3, 9);
      a = _ri(1, 3);
      for (var i = 0; i < 4; i++) {
        t.add(b * (a + i));
      }
      ans = b * (a + 4);
    } else if (l == 4) {
      a = _ri(1, 5);
      for (var i = 0; i < 4; i++) {
        t.add(a * (1 << i));
      }
      ans = a * 16;
    } else if (l == 5) {
      if (rnd() < 0.5) {
        a = _ri(1, 4);
        for (var i = 0; i < 5; i++) {
          t.add((a + i) * (a + i));
        }
        ans = (a + 5) * (a + 5);
      } else {
        a = _ri(1, 4);
        b = _ri(a, a + 3);
        t = [a, b];
        for (var i = 0; i < 4; i++) {
          t.add(t[t.length - 1] + t[t.length - 2]);
        }
        ans = t[t.length - 1] + t[t.length - 2];
      }
    } else {
      final kind = _ri(0, 2);
      int v;
      if (kind == 0) {
        v = _ri(1, 4);
        for (var i = 0; i < 5; i++) {
          t.add(v);
          v = v * 2 + 1;
        }
        ans = v;
      } else if (kind == 1) {
        v = _ri(1, 5);
        final p = _ri(2, 4);
        for (var i = 0; i < 6; i++) {
          t.add(v);
          v = i % 2 == 0 ? v + p : v * 2;
        }
        ans = v;
      } else {
        v = _ri(1, 9);
        var dd = _ri(1, 4);
        final c = _ri(2, 3);
        for (var i = 0; i < 5; i++) {
          t.add(v);
          v += dd;
          dd += c;
        }
        ans = v;
      }
    }
    return CbQuestion(type: 'number', title: '숫자 규칙', q: '규칙을 찾아 ? 에 들어갈 숫자를 숫자판으로 눌러요!', lines: ['${t.join(', ')}, ?'])
      ..answer = '$ans';
  }

  List<String> _chars(String w) => [for (final r in w.runes) String.fromCharCode(r)];

  CbQuestion genWord(int l) {
    final list = _words[l] ?? _words[1]!;
    final w = list[_ri(0, list.length - 1)];
    final ch = _chars(w);
    var mixed = w;
    var guard = 0;
    while (mixed == w && guard++ < 20) {
      mixed = _shuffle(List<String>.of(ch)).join();
    }
    final q = CbQuestion(
      type: 'text',
      title: '글자 순서 암호',
      q: '글자 순서가 뒤죽박죽이 됐어요! 바른 낱말은 무엇일까요?',
      lines: [_chars(mixed).join(' · ')],
      hint: '${ch.length}글자',
    )..answer = [cbNorm(w)];
    if (wordChoice) {
      final others = _shuffle(list.where((x) => x != w).toList());
      return _toChoice(q, [w, ...others.take(3)]);
    }
    return q;
  }

  CbQuestion _toChoice(CbQuestion q, List<String> opts) {
    final order = _shuffle([for (var k = 0; k < opts.length; k++) k]);
    q.type = 'choice';
    q.choices = [for (final k in order) opts[k]];
    q.answer = order.indexOf(0);
    q.hint = null;
    return q;
  }

  static String _first(Object? a) => a is List ? '${a.first}' : '$a';

  List<String> _textOptions(Map b, List pool) {
    final ch = b['choices'];
    if (ch is List && ch.length >= 4) return [for (final x in ch.take(4)) '$x'];
    final first = _first(b['answer']);
    final others = <String>[];
    for (final x in pool) {
      if (x['type'] == 'text') {
        final a = _first(x['answer']);
        if (a != first && !others.contains(a)) others.add(a);
      }
    }
    return [first, ..._shuffle(others).take(3)];
  }

  List<CbQuestion> buildQuestions(Map<String, dynamic>? bank) {
    final list = <CbQuestion>[];
    final src = (bank?['$level'] as List?) ?? const [];
    final pool = _shuffle(List<dynamic>.of(src));
    var nGen = (count / 2).ceil();
    final nBank = (count - nGen) < pool.length ? count - nGen : pool.length;
    nGen = count - nBank;
    for (var i = 0; i < pool.length; i++) {
      if (pool[i]['type'] == 'text') {
        pool.insert(0, pool.removeAt(i));
        break;
      }
    }
    for (var i = 0; i < nBank; i++) {
      final b = pool[i] as Map;
      final type = b['type'] as String;
      final q = CbQuestion(
        type: type,
        title: type == 'text' ? '수수께끼' : '암호 문제',
        q: '${b['q']}',
        lines: [for (final x in (b['lines'] as List?) ?? const []) '$x'],
        hint: b['hint'] as String?,
        calc: b['calc'] as String?,
      );
      if (type == 'choice') {
        final bc = [for (final x in b['choices'] as List) '$x'];
        final order = _shuffle([for (var k = 0; k < bc.length; k++) k]);
        q.choices = [for (final k in order) bc[k]];
        q.answer = order.indexOf(b['answer'] as int);
      } else if (type == 'text') {
        if (wordChoice) {
          _toChoice(q, _textOptions(b, pool));
        } else {
          final a = b['answer'];
          q.answer = [
            for (final x in (a is List ? a : [a])) cbNorm('$x'),
          ];
        }
      } else {
        q.answer = '${b['answer']}';
      }
      list.add(q);
    }
    final gens = _shuffle(<CbQuestion Function(int)>[
      genCalc,
      genSymbol,
      genPattern,
      genWord,
      if (level > 2) genCaesar,
    ]);
    for (var i = 0; i < nGen; i++) {
      list.add(gens[i % gens.length](level));
    }
    return _shuffle(list);
  }

  // ---------------- 진행 ----------------
  void load([Map<String, dynamic>? bank]) {
    questions = buildQuestions(bank ?? loadBank());
    onHud?.call(score: 0, time: timeLimit, text: '');
  }

  void start() {
    started = true;
    showQuestion();
  }

  void _after(double sec, void Function() fn) => _jobs.add(_Job(sec, fn));

  /// legacy tick(dt): 지연 실행 → 남은 시간 → 시간 끝이면 종료.
  void tick(double dt) {
    if (ended) return;
    for (var i = 0; i < _jobs.length; i++) {
      _jobs[i].t -= dt;
      if (_jobs[i].t <= 0) {
        final f = _jobs[i].fn;
        _jobs.removeAt(i);
        i--;
        f();
        if (ended) return;
      }
    }
    final left = timeLimit - now();
    onHud?.call(time: left);
    if (left <= 0) finish();
  }

  double get timeLeft => timeLimit - now();

  void showQuestion() {
    qi++;
    if (qi >= questions.length) {
      finish();
      return;
    }
    cur = questions[qi];
    locked = true;
    padValue = '';
    feedback = null;
    onQuestion?.call();
    onHud?.call(text: '문제 ${qi + 1}/${questions.length}');
    _after(lockSec, () {
      locked = false;
      qStart = now();
    });
  }

  bool get canInput => !ended && !locked && !paused;

  /// 보기 버튼
  void pressChoice(int i) {
    if (!canInput || cur == null || cur!.choices == null) return;
    final c = cur!;
    judge(i == c.answer, c.choices![c.answer as int]);
  }

  /// 숫자판 ('0'~'9', '⌫', '확인')
  void padKey(String k) {
    if (!canInput || cur == null) return;
    if (k == '⌫') {
      if (padValue.isNotEmpty) padValue = padValue.substring(0, padValue.length - 1);
    } else if (k == '확인') {
      if (padValue.isNotEmpty) judge(padValue == cur!.answer, cur!.answer as String);
      return;
    } else if (padValue.length < 6) {
      padValue += k;
    }
  }

  /// 글자 답 판정 (legacy judgeText). 빈 답이면 false (판정 안 함 → 화면은 입력칸에 다시 포커스).
  bool judgeText(String value) {
    if (ended || locked || cur == null || cur!.type != 'text') return false;
    final v = cbNorm(value);
    if (v.isEmpty) return false;
    final ans = (cur!.answer as List).cast<String>();
    judge(ans.contains(v), ans[0]);
    return true;
  }

  void judge(bool ok, String shown) {
    if (locked || ended) return;
    locked = true;
    answered++;
    var gained = 0;
    if (ok) {
      final t = now() - qStart - (extraTime[cur!.type] ?? 0);
      final x = ((bonusZero - t) / (bonusZero - bonusFull)).clamp(0.0, 1.0);
      final bonus = (bonusMax * x).round();
      gained = basePts + bonus;
      score += gained;
      correct++;
      onVibrate?.call(20);
    } else {
      onVibrate?.call(60);
    }
    onHud?.call(score: score);
    feedback = (ok: ok, gained: gained, shown: shown);
    onJudged?.call(ok, gained, shown);
    _after(ok ? fbOkSec : fbBadSec, showQuestion);
  }

  void finish() {
    if (ended) return;
    ended = true;
    locked = true;
    onComplete?.call();
  }

  void pause() => paused = true;
  void resume() => paused = false;

  void end() {
    ended = true;
    _jobs.clear();
  }

  Map<String, int> result() => {'score': score < 0 ? 0 : score, 'correct': correct, 'answered': answered};
}
