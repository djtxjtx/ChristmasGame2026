/// 크리스마스 타자 마법 — 규칙·낱말 고르기·점수 (legacy games/typing_magic/game.js 를 한 줄씩 옮김, 화면 없음).
///
/// 키보드 모드: [begin] → 글자를 쓸 때마다 [autoCheck] (조합이 끝난 값만), [확인]/완료 키 → [submitWord].
/// 한글 조합(IME) 중에는 판정하지 않는다 — 그 처리는 화면 쪽(typing_magic.dart)이 하고 여기에는 확정된 값만 들어온다.
/// 글자 블록 모드: [blockDown] (블록 번호). [switchToBlocks] = 키보드 → 블록 (되돌리기 없음, 지금 낱말 시간 이어짐).
/// 난수는 legacy 와 같은 순서로 [rnd] 에서 뽑는다 (낱말 섞기 → 블록 섞기 → 반짝이 위치).
library;

import 'dart:convert';

import 'rng.dart';
import 'words_data.dart';

/// legacy norm(): NFC · 공백 여러 개 → 하나 · 앞뒤 공백 제거
String tmNorm(String? s) => hangulNfc(s ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

/// legacy compact(): 공백 모두 제거
String tmCompact(String? s) => tmNorm(s).replaceAll(RegExp(r'\s'), '');

/// 한글 첫가끝(U+1100 조합형 자모)을 완성형 음절로 합친다 (NFC 중 한글 부분 — 산술 조합).
String hangulNfc(String s) {
  final cps = s.runes.toList();
  final out = <int>[];
  for (final c in cps) {
    if (out.isNotEmpty) {
      final last = out.last;
      if (last >= 0x1100 && last < 0x1113 && c >= 0x1161 && c < 0x1176) {
        out[out.length - 1] = 0xAC00 + ((last - 0x1100) * 21 + (c - 0x1161)) * 28;
        continue;
      }
      if (last >= 0xAC00 && last <= 0xD7A3 && (last - 0xAC00) % 28 == 0 && c > 0x11A7 && c < 0x11C3) {
        out[out.length - 1] = last + (c - 0x11A7);
        continue;
      }
    }
    out.add(c);
  }
  return String.fromCharCodes(out);
}

List<String> _chars(String s) => [for (final r in s.runes) String.fromCharCode(r)];

int lev(String a0, String b0) {
  final a = _chars(a0), b = _chars(b0);
  final m = a.length, n = b.length;
  var prev = [for (var j = 0; j <= n; j++) j];
  for (var i = 1; i <= m; i++) {
    final cur = <int>[i];
    for (var j = 1; j <= n; j++) {
      final x = prev[j] + 1, y = cur[j - 1] + 1, z = prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1);
      cur.add(x < y ? (x < z ? x : z) : (y < z ? y : z));
    }
    prev = cur;
  }
  return prev[n];
}

double similarity(String typed, String target) {
  final a = tmCompact(typed), b = tmCompact(target);
  final la = _chars(a).length, lb = _chars(b).length;
  final l = la > lb ? la : lb;
  if (l == 0) return 1;
  final v = 1 - lev(a, b) / l;
  return v < 0 ? 0 : v;
}

/// 단어 그림 (words.json pictures)
Map<String, dynamic>? loadWords() {
  try {
    return jsonDecode(kWordsJson) as Map<String, dynamic>;
  } catch (_) {
    return null;
  }
}

/// JS `+x || d` (숫자로 못 바꾸거나 0 이면 d)
double _num(Object? v, double d) {
  double? x;
  if (v is num) {
    x = v.toDouble();
  } else if (v is String) {
    x = double.tryParse(v.trim());
  } else if (v is bool) {
    x = v ? 1 : 0;
  }
  if (x == null || x.isNaN || x == 0) return d;
  return x;
}

/// JS Math.round (반올림: .5 는 위로)
int _jsRound(double x) => (x + 0.5).floor();

class TmBlock {
  TmBlock(this.ch);
  final String ch;
  bool used = false;
  bool help = false;
  double shakeAt = -1;
}

class TmSpark {
  TmSpark(this.emoji, this.left, this.top, this.at);
  final String emoji;
  final double left, top, at; // left·top: % (legacy 15~85, 30~70)
}

class TypingSim {
  TypingSim({
    required Map<String, dynamic> settings,
    required this.rnd,
    required this.now,
    required this.big,
    this.fxOn,
    this.onComplete,
    this.onHud,
    this.onVibrate,
    this.onChange,
  }) {
    k = _jsRound(_num(settings['word_count'], 8)).clamp(1, 15);
    t = _num(settings['time_limit'], 120);
    if (t < 10) t = 10;
    level = _jsRound(_num(settings['word_level'], 1)).clamp(1, 6);
    par = _num(settings['par_sec_per_char'], 2);
    if (par < 0.5) par = 0.5;
    startBlocks = _jsRound(_num(settings['input_mode'], 0)) == 1;
    allowBlocks = !startBlocks && _jsRound(_num(settings['allow_blocks'], 0)) == 1;
    picture = _jsRound(_num(settings['picture'], 0)) == 1;
    blocks = startBlocks;
  }

  final Rnd rnd;
  final double Function() now;
  final bool big;

  /// 반짝이를 띄우는지 (legacy: !ctx.lowFx && 키보드가 화면을 가리지 않을 때). 띄우면 난수를 2개씩 쓴다.
  final bool Function()? fxOn;
  final void Function()? onComplete;
  final void Function({int? score, double? time, String? text})? onHud;
  final void Function(int ms)? onVibrate;
  final void Function()? onChange;

  static const nextDelay = 0.7, helpAfter = 3;
  static const _vowSim = {
    0: [4, 2],
    4: [0, 6],
    8: [13, 12],
    13: [8, 18],
    18: [13, 20],
    20: [18, 1],
    1: [5, 0],
    5: [1, 4],
    2: [0],
    6: [4],
    12: [8],
    17: [13], //
  };
  static const _jongSim = {
    0: [4, 8], 4: [21, 0], 21: [4, 0], 8: [16, 0], 16: [8, 0], 1: [21, 0], 19: [0, 1], 7: [19, 0], 17: [16, 0], //
  };

  late final int k;
  late double t;
  late final int level;
  late double par;
  late final bool startBlocks, allowBlocks, picture;

  bool blocks = false, switched = false;
  int bPos = 0, bMist = 0;
  double nextAt = -1;
  bool bDone = false;
  List<TmBlock> blockList = [];

  List<String> words = [];
  Map<String, dynamic> pictures = {};
  int idx = -1;
  double shownAt = 0;
  bool started = false, ended = false, judging = false, paused = false;
  double total = 0, accSum = 0;
  int correct = 0, answered = 0;
  int _lastSec = -1;

  /// 화면 글자
  String label = '';
  String fbText = '', fbCls = '';
  double fbTimer = 0;
  String topR = '맞힌 낱말 0';
  int topIdx = 0; // '낱말 N / K' 의 N
  final List<TmSpark> sparks = [];

  String get word => (idx >= 0 && idx < words.length) ? words[idx] : '';
  String get wordShown => _shownWord;
  String _shownWord = '🎄';
  String get pic => (picture ? (pictures[_shownWord] as String?) : null) ?? '';

  double speedFactor(String target, double tt) {
    final n = _chars(tmCompact(target)).length;
    final fast = 0.35 * n + 0.5;
    final p0 = par * n + 2;
    final p = p0 > fast + 1 ? p0 : fast + 1;
    return ((p - tt) / (p - fast)).clamp(0.0, 1.0);
  }

  List<T> _shuffle<T>(List<T> a) => legacyShuffle(rnd, a);
  List<String> syl(String w) => _chars(tmCompact(w));

  // ---------------- 준비 ----------------
  void pickWords(Map<String, dynamic>? data) {
    data ??= {};
    pictures = (data['pictures'] as Map?)?.cast<String, dynamic>() ?? {};
    final src = (data['lv$level'] as List?) ?? (data['lv1'] as List?) ?? const [];
    var list = [for (final x in src) tmNorm('$x')].where((w) => w.isNotEmpty).toList();
    final minN = k < 4 ? k : 4;
    if (startBlocks) {
      final f = list.where((w) => syl(w).length <= 8).toList();
      if (f.length >= minN) list = f;
    }
    if (picture) {
      final p = list.where((w) => pictures[w] != null && '${pictures[w]}'.isNotEmpty).toList();
      if (p.length >= minN) list = p;
    }
    if (list.isEmpty) list = ['산타', '선물', '트리'];
    var pool = <String>[];
    while (pool.length < k) {
      pool = [...pool, ..._shuffle(List<String>.of(list))];
    }
    words = pool.sublist(0, k);
  }

  void load([Map<String, dynamic>? data]) {
    label = blocks ? '🪄 이 낱말을 글자 블록으로 만들어요' : '🪄 이 낱말을 똑같이 써요';
    onHud?.call(score: 0, time: t, text: '');
    pickWords(data ?? loadWords());
  }

  /// legacy start(): 블록 모드면 바로 첫 낱말
  void start() {
    if (blocks) {
      started = true;
      idx = 0;
      showBlocks(false);
    }
    _changed();
  }

  void _changed() => onChange?.call();

  void _showWordText(String w) {
    _shownWord = w;
    topIdx = idx + 1;
  }

  void _showWord() {
    _showWordText(words[idx]);
    shownAt = now();
  }

  /// 키보드 모드 [✨ 마법 시작!]
  bool begin() {
    if (started || ended || blocks) return false;
    started = true;
    idx = 0;
    _showWord();
    _changed();
    return true;
  }

  double _addWord(double acc, double sf, bool exact) {
    final ws = acc * (100 + 50 * sf);
    total += ws;
    answered++;
    accSum += acc;
    if (exact) correct++;
    onHud?.call(score: score);
    return ws;
  }

  /// 판정. 결과: 'empty' (빈 값 → 화면이 입력칸에 다시 포커스), 'judged', null (판정 안 함)
  String? submitWord(String value) {
    if (blocks || !started || ended || judging || idx < 0 || idx >= k || paused) return null;
    final typed = tmNorm(value);
    if (typed.isEmpty) {
      setFb('먼저 낱말을 써 주세요 ✍️', 'mid');
      _changed();
      return 'empty';
    }
    judging = true;
    final target = words[idx];
    final acc = similarity(typed, target);
    final tt = now() - shownAt;
    final sf = speedFactor(target, tt < 0 ? 0 : tt);
    final exact = tmCompact(typed) == tmCompact(target);
    final ws = _addWord(acc, sf, exact);
    if (exact) {
      setFb(sf > 0.5 ? '번개처럼 정확해요! ⚡ +${_jsRound(ws)}' : '정확해요! ✨ +${_jsRound(ws)}', 'good');
      _sparkle(sf > 0.5 ? 6 : 4);
      onVibrate?.call(20);
    } else if (acc >= 0.6) {
      setFb('아깝다! 정확도 ${_jsRound(acc * 100)}% (정답: $target)', 'mid');
    } else {
      setFb('정답은 「$target」 였어요', 'bad');
    }
    idx++;
    judging = false;
    if (idx >= k) {
      finish();
      return 'judged';
    }
    _showWord();
    _changed();
    return 'judged';
  }

  /// 조합이 끝난 입력값이 낱말과 똑같으면 바로 판정 (legacy autoCheck)
  bool autoCheck(String value) {
    if (blocks || !started || ended || idx < 0 || idx >= k) return false;
    final c = tmCompact(value);
    if (c == tmCompact(words[idx]) && c.isNotEmpty) return submitWord(value) == 'judged';
    return false;
  }

  int get score {
    final v = _jsRound(1000 * total / (150 * k));
    return v < 0 ? 0 : (v > 1000 ? 1000 : v);
  }

  void finish() {
    if (ended) return;
    setFb(answered >= k ? '마법 완성! 🎄✨' : '시간이 끝났어요!', 'good');
    ended = true;
    _changed();
    onComplete?.call();
  }

  void setFb(String text, String cls) {
    fbText = text;
    fbCls = cls;
    fbTimer = now() + 2.5;
  }

  void _sparkle(int n) {
    if (!(fxOn?.call() ?? false)) return;
    const items = ['✨', '⭐', '❄️', '🎁'];
    for (var i = 0; i < n; i++) {
      final left = 15 + rnd() * 70;
      final top = 30 + rnd() * 40;
      sparks.add(TmSpark(items[i % items.length], left, top, now()));
    }
    while (sparks.length > 12) {
      sparks.removeAt(0);
    }
  }

  // ---------------- 글자 블록 ----------------
  List<String> confusable(String ch) {
    final c = ch.codeUnitAt(0) - 0xAC00;
    if (c < 0 || c > 11171) return const [];
    final cho = c ~/ 588, jung = (c % 588) ~/ 28, jong = c % 28;
    final out = <String>[];
    for (final j in _jongSim[jong] ?? const [0]) {
      out.add(String.fromCharCode(0xAC00 + cho * 588 + jung * 28 + j));
    }
    for (final v in _vowSim[jung] ?? const <int>[]) {
      out.add(String.fromCharCode(0xAC00 + cho * 588 + v * 28 + jong));
    }
    return out;
  }

  List<String> extrasFor(String word, int n) {
    final t = syl(word);
    var cand = <String>[];
    for (final ch in t) {
      cand = [...cand, ...confusable(ch)];
    }
    final filtered = <String>[];
    for (var i = 0; i < cand.length; i++) {
      final x = cand[i];
      if (!t.contains(x) && cand.indexOf(x) == i) filtered.add(x);
    }
    cand = _shuffle(filtered);
    final out = cand.take(n).toList();
    final others = _shuffle([for (final w in words) ...syl(w)]);
    for (var i = 0; i < others.length && out.length < n; i++) {
      if (!t.contains(others[i]) && !out.contains(others[i])) out.add(others[i]);
    }
    return out;
  }

  int get blockCols => blockList.length <= 4 ? 2 : (blockList.length <= 9 ? 3 : 4);

  void showBlocks(bool keepTime) {
    final w = words[idx], t = syl(w);
    _showWordText(w);
    bPos = 0;
    bMist = 0;
    bDone = false;
    blockList = [
      for (final ch in _shuffle([...t, ...extrasFor(w, 2)])) TmBlock(ch),
    ];
    if (!keepTime) shownAt = now();
  }

  /// 채운 칸 (블록 모드)
  List<String> get slots => syl(_shownWord);

  /// 블록 누름 (legacy onBlockDown)
  void blockDown(int i) {
    if (i < 0 || i >= blockList.length) return;
    final b = blockList[i];
    if (!blocks || !started || ended || bDone || b.used || paused || idx < 0 || idx >= k) return;
    final t = syl(words[idx]);
    if (b.ch == t[bPos]) {
      b.used = true;
      b.help = false;
      bPos++;
      onVibrate?.call(15);
      if (bPos >= t.length) {
        _wordDone();
      } else if (bMist >= helpAfter) {
        _helpNext();
      }
    } else {
      bMist++;
      b.shakeAt = now();
      onVibrate?.call(110);
      setFb(bMist >= helpAfter ? '반짝이는 글자를 눌러 봐요 ✨' : '앗! 낱말을 다시 보고 차례대로 눌러요', 'mid');
      if (bMist >= helpAfter) _helpNext();
    }
    _changed();
  }

  void _helpNext() {
    final t = syl(words[idx]);
    for (final b in blockList) {
      if (!b.used && b.ch == t[bPos]) {
        b.help = true;
        return;
      }
    }
  }

  void _wordDone() {
    bDone = true;
    final acc = 1 - 0.2 * bMist < 0.4 ? 0.4 : 1 - 0.2 * bMist;
    final tt = now() - shownAt;
    final sf = speedFactor(words[idx], tt < 0 ? 0 : tt);
    final ws = _addWord(acc, sf, bMist == 0);
    setFb(bMist == 0 ? '완벽해요! ✨ +${_jsRound(ws)}' : '잘했어요! 🎄 +${_jsRound(ws)}', 'good');
    _sparkle(bMist == 0 ? 6 : 4);
    topR = '맞힌 낱말 $correct';
    idx++;
    if (idx >= k) {
      finish();
      return;
    }
    nextAt = now() + nextDelay;
  }

  /// 키보드 → 글자 블록 (allow_blocks). 되돌리기 없음. 지금 낱말은 처음부터 블록으로, 걸린 시간은 이어서.
  bool switchToBlocks() {
    if (blocks || ended || paused) return false;
    blocks = true;
    switched = true;
    label = '🪄 이 낱말을 글자 블록으로 만들어요';
    final keep = started && idx >= 0;
    started = true;
    if (idx < 0) idx = 0;
    showBlocks(keep);
    setFb('글자 블록을 차례대로 눌러요 👆', 'mid');
    _changed();
    return true;
  }

  // ---------------- 시계 ----------------
  void tick() {
    final n = now();
    final left = t - n;
    final sec = (left < 0 ? 0 : left).ceil();
    if (sec != _lastSec) {
      _lastSec = sec;
      onHud?.call(time: left);
      if (!blocks) topR = '맞힌 낱말 $correct';
    }
    if (blocks && nextAt >= 0 && n >= nextAt && !ended) {
      nextAt = -1;
      showBlocks(false);
      _changed();
    }
    if (fbTimer != 0 && n > fbTimer) {
      fbTimer = 0;
      if (!ended) {
        fbText = '';
        fbCls = '';
      }
    }
    if (left <= 0 && !ended) finish();
  }

  void pause() => paused = true;

  void resume() {
    paused = false;
    if (started && !ended && !blocks) setFb('입력칸을 눌러 계속 써요 ✍️', 'mid');
  }

  void end() => ended = true;

  Map<String, int> result() => {
    'score': score,
    'correct': correct,
    'answered': answered,
    'accuracy': answered > 0 ? _jsRound(100 * accSum / answered) : 0,
  };
}
