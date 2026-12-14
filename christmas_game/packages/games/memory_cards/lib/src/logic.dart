/// 크리스마스 기억 카드 — 게임 규칙 (그림·Flutter 와 무관한 순수 계산).
///
/// legacy games/memory_cards/game.js 의 카드 섞기·tapCard()·도움(pair_hint)·update()·점수를 줄 단위로 옮겼다.
/// 점수 = 맞춘 짝 × 100 − 틀린 횟수 × 10 + (모두 맞추면 남은 시간(초, 내림) × time_bonus), 0점 미만 없음.
library;

import 'dart:math' as math;

import 'js.dart';

const memorySymbols = ['🎄', '🎅', '⛄', '🦌', '🎁', '🔔', '⭐', '🍪', '🧦', '❄️', '🕯️', '🍬'];
const memoryColors = [
  0xFFE8F7EC, 0xFFFFE9E9, 0xFFEAF3FF, 0xFFF6ECDF, 0xFFFFF0F6, 0xFFFFF7D6, //
  0xFFFFFBE0, 0xFFF8EADB, 0xFFF3E9FF, 0xFFE6FBFF, 0xFFFFF1E3, 0xFFFFE8F3,
];

class MemoryCard {
  MemoryCard(this.sym);
  final int sym;
  bool open = true, done = false, bad = false, hint = false;
}

/// 카드 배치 (legacy layout() 결과, 게임 영역 좌표).
class MemoryLayout {
  MemoryLayout(this.rects, this.cardW, this.cardH);
  final List<({double x, double y})> rects;
  final double cardW, cardH;
}

class MemoryLogic {
  MemoryLogic({required Map<String, dynamic> settings, required this.levelNum, required this.big, required this.random, this.onMatch, this.onMiss}) {
    final s = settings;
    final p = sInt(s, 'pairs');
    pairs = math.max(3, math.min(10, p == 0 ? 6 : p));
    time = jsOr(sNum(s, 'time_limit'), 60);
    peek = jsMax(0, jsOr(sNum(s, 'peek_sec'), 0));
    timePts = !s.containsKey('time_bonus') ? 3 : jsMax(0, jsMin(5, jsOr(sNum(s, 'time_bonus'), 0)));
    mismatchShow = (big || levelNum <= 2) ? 1.1 : 0.75;
    pairHint = sNum(s, 'pair_hint') == 1;
    // legacy load(): 그림 고르기 → 두 장씩 → 섞기
    final picks = _shuffle(List.generate(memorySymbols.length, (i) => i)).sublist(0, pairs);
    final deck = _shuffle([...picks, ...picks]);
    cards = [for (final si in deck) MemoryCard(si)];
    message = '👀 카드를 잘 기억해요!';
    if (peek <= 0) {
      phase = 'play';
      for (final c in cards) {
        c.open = false;
      }
      message = '같은 그림 두 장을 찾아요!';
    }
  }

  static const pairPts = 100, missPts = 10;
  static const hintShow = 1.2;

  final int levelNum;
  final bool big;
  final double Function() random;
  final void Function()? onMatch, onMiss;

  late final int pairs;
  late final double time, peek, timePts, mismatchShow;
  late final bool pairHint;
  late final List<MemoryCard> cards;

  String phase = 'peek'; // peek | play | done
  MemoryCard? first, second, hintCard;
  double hideAt = 0, doneAt = 0, hintUntil = 0;
  int matched = 0, misses = 0, missStreak = 0, maxStreak = 0, hints = 0;
  double bonus = 0;
  int _peekShown = -1;
  String message = '';
  bool ended = false;

  List<int> _shuffle(List<int> a) {
    for (var i = a.length - 1; i > 0; i--) {
      final j = (random() * (i + 1)).floor();
      final t = a[i];
      a[i] = a[j];
      a[j] = t;
    }
    return a;
  }

  int get score => jsRound(math.max(0, matched * pairPts - misses * missPts + bonus).toDouble());

  void _hidePending() {
    if (first != null && second != null) {
      first!
        ..open = false
        ..bad = false;
      second!
        ..open = false
        ..bad = false;
    }
    first = second = null;
    hideAt = 0;
  }

  /// legacy tapCard(c). [el] = ctx.elapsed().
  void tapCard(int i, double el) {
    if (ended || i < 0 || i >= cards.length) return;
    final c = cards[i];
    if (phase != 'play' || c.done) return;
    if (second != null) _hidePending();
    if (c.open) return;
    c.open = true;
    if (first == null) {
      first = c;
      _maybeHint(c, el);
      return;
    }
    _clearHint();
    second = c;
    if (first!.sym == second!.sym) {
      first!.done = second!.done = true;
      first = second = null;
      matched++;
      missStreak = 0;
      onMatch?.call();
      if (matched == pairs) {
        bonus = jsMax(0, time - el).floorToDouble() * timePts;
        phase = 'done';
        doneAt = el + 0.7;
        message = '🎉 모두 찾았어요! 시간 보너스 +${_fmt(bonus)}';
      }
    } else {
      misses++;
      missStreak++;
      maxStreak = math.max(maxStreak, missStreak);
      first!.bad = second!.bad = true;
      hideAt = el + mismatchShow;
      onMiss?.call();
    }
  }

  static String _fmt(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  void _maybeHint(MemoryCard c, double el) {
    if (!pairHint || missStreak < 2) return;
    for (final o in cards) {
      if (!identical(o, c) && !o.done && o.sym == c.sym) {
        _clearHint();
        hintCard = o..hint = true;
        hintUntil = el + hintShow;
        hints++;
        return;
      }
    }
  }

  void _clearHint() {
    hintCard?.hint = false;
    hintCard = null;
    hintUntil = 0;
  }

  /// legacy update(). 끝났으면 true.
  bool update(double el) {
    if (ended) return true;
    final left = time - el;
    if (phase == 'peek' && el < peek) {
      final pc = (peek - el).ceil();
      if (pc != _peekShown) {
        _peekShown = pc;
        message = '👀 카드를 잘 기억해요! $pc';
      }
    }
    if (phase == 'peek' && el >= peek) {
      phase = 'play';
      for (final c in cards) {
        c.open = false;
      }
      message = '같은 그림 두 장을 찾아요!';
    }
    if (hideAt != 0 && el >= hideAt) _hidePending();
    if (hintUntil != 0 && el >= hintUntil) _clearHint();
    if ((phase == 'done' && el >= doneAt) || (phase != 'done' && left <= 0)) ended = true;
    return ended;
  }

  /// HUD 남은 시간 (legacy: 다 맞추면 그때의 남은 시간에서 멈춤).
  double hudTime(double el) => phase == 'done' ? time - (doneAt - 0.7) : time - el;

  /// legacy submit().
  Map<String, int> result() => {'score': score, 'matched': matched, 'misses': misses};

  /// legacy layout(): 카드가 가장 커지는 열 수를 골라 배치 (아래 30px 는 안내 문구 자리).
  MemoryLayout layout(double w, double h) {
    final n = cards.length;
    final gap = w < 360 ? 6.0 : 8.0, pad = 8.0;
    final availW = w - pad * 2, availH = h - pad * 2 - 30;
    ({int c, int r, double w, double h, double sc})? best;
    for (var c = 2; c <= 6; c++) {
      final r = (n / c).ceil();
      final cw = (availW - gap * (c - 1)) / c, ch = (availH - gap * (r - 1)) / r;
      final ww = jsMin(cw, ch), hh = jsMin(ch, ww * 1.3);
      final sc = jsMin(ww, hh) - (c * r - n) * 0.5;
      if (best == null || sc > best.sc) best = (c: c, r: r, w: ww, h: hh, sc: sc);
    }
    final b = best!;
    final cw2 = b.w.floorToDouble(), ch2 = b.h.floorToDouble();
    final totalW = b.c * cw2 + (b.c - 1) * gap, totalH = b.r * ch2 + (b.r - 1) * gap;
    final left = jsRound((w - totalW) / 2).toDouble();
    final top = jsRound(pad + (availH - totalH) / 2).toDouble();
    final rects = <({double x, double y})>[];
    for (var i = 0; i < n; i++) {
      final row = i ~/ b.c, col = i % b.c;
      final inRow = row == b.r - 1 ? n - row * b.c : b.c;
      final offset = (b.c - inRow) * (cw2 + gap) / 2;
      rects.add((x: left + jsRound(offset + col * (cw2 + gap)), y: top + row * (ch2 + gap)));
    }
    return MemoryLayout(rects, cw2, ch2);
  }
}
