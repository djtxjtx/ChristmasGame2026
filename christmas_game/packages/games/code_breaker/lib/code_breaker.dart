/// 마법의 암호 해독 (legacy games/code_breaker 를 Flutter 로 옮김).
///
/// 문제·점수·결과 키는 [CodeBreakerSim] (legacy 와 같음). 화면은 위젯(카드 + 보기 버튼 / 숫자판 / 글자 입력칸).
/// 글자 입력칸은 Flutter [EditableText] (휴대폰 글자판). 한글 조합 중에 [확인]을 누르면 legacy 처럼
/// 조합이 끝난 뒤(composing 범위가 사라진 뒤) 판정하고, 400ms 안에 안 끝나면 그때 값으로 판정한다.
library;

import 'dart:async';
import 'dart:convert';

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'src/cb_sim.dart';
import 'src/emoji_text.dart';
import 'src/web_bridge.dart';

/// 프레임워크가 부르는 진입점.
MiniGame createGame() => CodeBreakerGame();

const _padKeys = ['1', '2', '3', '⌫', '4', '5', '6', '0', '7', '8', '9', '확인'];

class CodeBreakerGame extends MiniGame {
  late GameContext ctx;
  late CodeBreakerSim sim;
  void Function()? _stopLoop;

  final _tc = TextEditingController();
  final _fn = FocusNode(debugLabel: 'cb-input');
  bool _pendingJudge = false;
  Timer? _judgeFallback;
  int _shownQi = -1;
  double _fbAt = 0;

  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    sim = CodeBreakerSim(
      settings: ctx.settings,
      rnd: ctx.random.next,
      now: () => ctx.elapsed,
      levelNum: ctx.levelNum,
      onHud: ({int? score, double? time, String? text}) => ctx.hud(score: score, time: time, text: text),
      onVibrate: ctx.vibrate,
      onQuestion: _onQuestion,
      onJudged: (ok, gained, shown) => _fbAt = ctx.elapsed,
      onComplete: () => ctx.finish(sim.score, {'correct': sim.correct, 'answered': sim.answered}),
    );
    sim.load();
    _tc.addListener(_onText);
    _unhookIme = onImeCompositionEnd(_onDomCompositionEnd);
    _unhookBlur = onDomInputBlur(_onDomInputBlur);
    ctx.setDebugTargets(_targets);
    exposeDebug('__code_breakerDebug', _debugJson);
  }

  @override
  void start() {
    _stopLoop = ctx.loop((dt) {
      sim.tick(dt);
      ctx.frame.tick();
    });
    sim.start();
  }

  @override
  void pause() {
    sim.pause();
    _judgeFallback?.cancel();
    _pendingJudge = false;
    _fn.unfocus();
  }

  @override
  void resume() => sim.resume();

  @override
  void end() {
    sim.end();
    _stopLoop?.call();
    _stopLoop = null;
    _judgeFallback?.cancel();
    _fn.unfocus();
  }

  @override
  void destroy() {
    removeDebug('__code_breakerDebug');
    _unhookIme?.call();
    _unhookBlur?.call();
    _judgeFallback?.cancel();
    _tc.dispose();
    _fn.dispose();
  }

  // ---------------- 글자 입력 (한글 조합 안전) ----------------
  void _onQuestion() {
    _pendingJudge = false;
    _judgeFallback?.cancel();
    if (_tc.text.isNotEmpty) _tc.value = TextEditingValue.empty;
  }

  /// 조합 중: Flutter 가 알려 주는 조합 범위 또는 브라우저 compositionstart~end (접근성이 켜진 웹에서는 앞의 것이 오지 않음)
  bool get _composing {
    final c = _tc.value.composing;
    return (c.isValid && !c.isCollapsed) || imeComposing;
  }

  void Function()? _unhookIme;
  void Function()? _unhookBlur;

  /// 브라우저 입력 요소의 포커스가 빠졌는데 FocusNode 는 포커스로 남은 경우(접근성 켜짐 + 버튼 누름) FocusNode 를 맞춘다
  /// → 입력칸을 다시 누르면 requestFocus 가 제대로 글자판을 연다.
  void _onDomInputBlur() {
    Timer(const Duration(milliseconds: 50), () {
      if (!domTextInputFocused && _fn.hasFocus) _fn.unfocus();
    });
  }

  /// 브라우저 compositionend → 조합 중에 [확인]을 눌렀으면 이제 판정 (legacy compositionend)
  void _onDomCompositionEnd() {
    Timer.run(() {
      if (_pendingJudge && !sim.ended) {
        _pendingJudge = false;
        _judgeFallback?.cancel();
        _judgeText();
      }
    });
  }

  void _onText() {
    if (_pendingJudge && !_composing) {
      _pendingJudge = false;
      _judgeFallback?.cancel();
      _judgeText();
    }
    ctx.frame.tick();
  }

  void _requestTextJudge() {
    if (!sim.canInput || ctx.isPaused || sim.cur?.type != 'text') return;
    if (_composing) {
      // 조합이 끝난 뒤(composing 범위가 사라진 뒤) 판정. 포커스를 빼면 브라우저가 조합을 확정한다.
      _pendingJudge = true;
      _fn.unfocus();
      _judgeFallback?.cancel();
      _judgeFallback = Timer(const Duration(milliseconds: 400), () {
        if (_pendingJudge && !sim.ended) {
          _pendingJudge = false;
          _judgeText();
        }
      });
      return;
    }
    _judgeText();
  }

  void _judgeText() {
    if (sim.judgeText(_tc.text)) {
      _fn.unfocus();
    } else if (!sim.ended && !sim.locked) {
      _fn.requestFocus();
    }
    ctx.frame.tick();
  }

  // ---------------- 자동 테스트 창구 ----------------
  final _rootKey = GlobalKey();
  final _choiceKeys = List.generate(4, (_) => GlobalKey());
  final _padKeyW = {for (final k in _padKeys) k: GlobalKey()};
  final _inputKey = GlobalKey();
  final _okKey = GlobalKey();

  Rect? _rect(GlobalKey k, [GlobalKey? root]) {
    final ro = k.currentContext?.findRenderObject() as RenderBox?;
    if (ro == null || !ro.attached) return null;
    final anc = root?.currentContext?.findRenderObject();
    return ro.localToGlobal(Offset.zero, ancestor: anc) & ro.size;
  }

  List<Offset> _targets() {
    final c = sim.cur;
    if (c == null || sim.locked || sim.ended) return const [];
    Rect? r;
    if (c.type == 'choice') {
      final i = c.answer as int;
      if (i < _choiceKeys.length) r = _rect(_choiceKeys[i], _rootKey);
    } else if (c.type == 'number') {
      final ans = c.answer as String;
      final pv = sim.padValue;
      final k = !ans.startsWith(pv) ? '⌫' : (pv.length < ans.length ? ans[pv.length] : '확인');
      r = _rect(_padKeyW[k]!, _rootKey);
    }
    return [if (r != null) r.center];
  }

  /// 지금 화면의 누르는 곳(보기·숫자판·입력칸·확인) 중 가장 작은 변 (px). 자동 테스트용.
  double debugMinTarget() {
    var m = double.infinity;
    for (final k in [..._choiceKeys, ..._padKeyW.values, _inputKey, _okKey]) {
      final r = _rect(k);
      if (r == null) continue;
      if (r.width < m) m = r.width;
      if (r.height < m) m = r.height;
    }
    return m;
  }

  String _debugJson() {
    List<double>? rr(GlobalKey k) {
      final r = _rect(k);
      return r == null ? null : [r.left, r.top, r.width, r.height];
    }

    final c = sim.cur;
    final type = c?.type;
    return jsonEncode({
      'current': c == null
          ? null
          : {'index': sim.qi, 'type': type, 'answer': c.answer, 'locked': sim.locked, 'calc': c.calc},
      'level': sim.level,
      'wordChoice': sim.wordChoice,
      'count': sim.questions.length,
      'types': [for (final q in sim.questions) q.type],
      'calcs': [for (final q in sim.questions) q.calc],
      'score': sim.score,
      'padValue': sim.padValue,
      'text': _tc.text,
      'composing': _composing,
      'pendingJudge': _pendingJudge,
      'focused': _fn.hasFocus,
      'feedback': sim.feedback == null
          ? null
          : {'ok': sim.feedback!.ok, 'gained': sim.feedback!.gained, 'shown': sim.feedback!.shown},
      'choices': type == 'choice'
          ? [for (var i = 0; i < (c!.choices?.length ?? 0) && i < 4; i++) rr(_choiceKeys[i])]
          : const [],
      'keys': type == 'number' ? {for (final k in _padKeys) k: rr(_padKeyW[k]!)} : null,
      'input': type == 'text' ? rr(_inputKey) : null,
      'ok': type == 'text' ? rr(_okKey) : null,
      'minTarget': debugMinTarget().isFinite ? debugMinTarget() : null,
    });
  }

  // ---------------- 화면 ----------------
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: ctx.frame, builder: (context, _) => _view());

  Widget _view() {
    return LayoutBuilder(
      builder: (context, cons) {
        final big = ctx.bigTouch;
        // legacy fitCard(): 화면이 작으면 cb-compact / cb-tight
        final compact = cons.maxHeight < 600;
        final tight = cons.maxHeight < 500;
        final c = sim.cur;
        if (c != null && sim.qi != _shownQi) _shownQi = sim.qi;
        return Container(
          key: _rootKey,
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -1),
              radius: 1.4,
              colors: [Color(0xFF3B1D6E), Color(0xFF160B33)],
              stops: [0, 0.7],
            ),
          ),
          child: Stack(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(big ? 8 : 12, compact ? 6 : 10, big ? 8 : 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _card(c, compact, tight)),
                    SizedBox(height: compact ? 6 : 8),
                    if (c != null)
                      Opacity(
                        opacity: sim.locked && !sim.ended ? 0.6 : 1,
                        child: KeyedSubtree(key: ValueKey('ans${sim.qi}'), child: _answer(c, big, compact, tight)),
                      ),
                  ],
                ),
              ),
              if (sim.feedback != null) _feedback(cons),
            ],
          ),
        );
      },
    );
  }

  Widget _card(CbQuestion? c, bool compact, bool tight) {
    const white = Color(0xFFFFFFFF);
    final lineFs = tight ? 17.0 : (compact ? 20.0 : 24.0);
    final textFs = tight ? 14.0 : (compact ? 15.0 : 17.0);
    final body = c == null
        ? EmojiText(
            '암호 문제를 준비하고 있어요…',
            style: TextStyle(fontSize: textFs, color: white),
            textAlign: TextAlign.start,
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!tight)
                Text(
                  '암호 ${sim.qi + 1} / ${sim.questions.length}',
                  style: const TextStyle(fontSize: 13, color: Color(0xFFFFD978), fontWeight: FontWeight.w700),
                ),
              if (!tight) const SizedBox(height: 4),
              EmojiText(
                '🔐 ${c.title}',
                style: TextStyle(fontSize: tight ? 15 : 18, fontWeight: FontWeight.w800, color: white),
                textAlign: TextAlign.start,
              ),
              SizedBox(height: compact ? 4 : 6),
              EmojiText(
                c.q,
                style: TextStyle(fontSize: textFs, height: compact ? 1.35 : 1.45, color: white),
                textAlign: TextAlign.start,
              ),
              if (c.lines.isNotEmpty) ...[
                SizedBox(height: compact ? 8 : 12),
                Container(
                  padding: EdgeInsets.symmetric(vertical: tight ? 6 : 10, horizontal: tight ? 4 : 6),
                  decoration: BoxDecoration(color: const Color(0x47000000), borderRadius: BorderRadius.circular(12)),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < c.lines.length; i++) ...[
                        if (i > 0) SizedBox(height: tight ? 3 : 6),
                        EmojiText(
                          c.lines[i],
                          style: TextStyle(
                            fontSize: lineFs,
                            height: compact ? 1.25 : 1.3,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1,
                            color: white,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          );
    return Container(
      padding: EdgeInsets.symmetric(vertical: compact ? 6 : 10, horizontal: compact ? 10 : 12),
      decoration: BoxDecoration(
        color: const Color(0x14FFFFFF),
        border: Border.all(color: const Color(0x80FFD778), width: 2),
        borderRadius: BorderRadius.circular(16),
      ),
      // 넘치면 카드 내용을 통째로 줄인다 (legacy 는 글자 크기를 단계적으로 줄임)
      child: LayoutBuilder(
        builder: (context, cc) => FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.center,
          child: SizedBox(width: cc.maxWidth, child: body),
        ),
      ),
    );
  }

  Widget _answer(CbQuestion c, bool big, bool compact, bool tight) {
    if (c.type == 'choice' || (sim.wordChoice && c.choices != null)) return _choices(c, big, compact, tight);
    if (c.type == 'number') return _pad(big, compact, tight);
    return _textRow(c, big);
  }

  Widget _choices(CbQuestion c, bool big, bool compact, bool tight) {
    final h = big ? 64.0 : (compact ? 52.0 : 60.0);
    final fs = big ? (tight ? 17.0 : 19.0) : (compact ? 16.0 : 18.0);
    final ch = c.choices!;
    Widget btn(int i) => Expanded(
      child: _PressButton(
        key: _choiceKeys[i],
        minHeight: h,
        radius: 14,
        gradient: const [Color(0xFF2F8F5B), Color(0xFF1D6B40)],
        shadow: const Color(0xFF11432A),
        shadowY: 4,
        label: ch[i],
        onTap: () {
          if (ctx.isPaused) return;
          sim.pressChoice(i);
          ctx.frame.tick();
        },
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: EmojiText(
            ch[i],
            style: TextStyle(fontSize: fs, fontWeight: FontWeight.w700, color: const Color(0xFFFFFFFF)),
          ),
        ),
      ),
    );
    final rows = <Widget>[];
    for (var i = 0; i < ch.length; i += 2) {
      if (i > 0) rows.add(const SizedBox(height: 8));
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [btn(i), const SizedBox(width: 8), if (i + 1 < ch.length) btn(i + 1) else const Spacer()],
          ),
        ),
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, children: rows);
  }

  Widget _pad(bool big, bool compact, bool tight) {
    final keyH = big ? 64.0 : (compact ? 48.0 : 50.0);
    final keyFs = big ? 26.0 : (compact ? 21.0 : 24.0);
    final dispH = big && tight ? 40.0 : (compact ? 44.0 : 50.0);
    final gap = big ? 5.0 : 6.0;
    Widget key(String k) {
      final ok = k == '확인', del = k == '⌫';
      return Expanded(
        child: _PressButton(
          key: _padKeyW[k],
          minHeight: keyH,
          radius: 12,
          color: ok ? const Color(0xFFC0392B) : (del ? const Color(0xFF6B3A5A) : const Color(0xFF4A3A8C)),
          shadow: ok ? const Color(0xFF6E1D14) : const Color(0xFF251A52),
          shadowY: 3,
          label: del ? '지우기' : k,
          onTap: () {
            if (ctx.isPaused) return;
            sim.padKey(k);
            ctx.frame.tick();
          },
          child: Text(
            k,
            style: TextStyle(
              fontSize: ok ? 20 : keyFs,
              fontWeight: FontWeight.w800,
              color: const Color(0xFFFFFFFF),
              height: 1.1,
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Container(
            height: dispH,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFF0B0620),
              border: Border.all(color: const Color(0xFFFFD978), width: 2),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              sim.padValue,
              style: TextStyle(
                fontSize: dispH * 0.6,
                fontWeight: FontWeight.w800,
                letterSpacing: 6,
                color: const Color(0xFFFFE9A8),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        for (var r = 0; r < 3; r++) ...[
          if (r > 0) SizedBox(height: gap),
          Row(
            children: [
              for (var i = 0; i < 4; i++) ...[if (i > 0) SizedBox(width: gap), key(_padKeys[r * 4 + i])],
            ],
          ),
        ],
      ],
    );
  }

  Widget _textRow(CbQuestion c, bool big) {
    final h = big ? 64.0 : 54.0;
    final placeholder = c.hint != null ? '정답 (${c.hint})' : '정답을 써요';
    const ts = TextStyle(fontSize: 22, color: Color(0xFF222222), height: 1.2);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (!ctx.isPaused && !sim.ended) _fn.requestFocus();
                },
                child: Container(
                  key: _inputKey,
                  height: h,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.centerLeft,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFFFF),
                    border: Border.all(color: const Color(0xFFFFD978), width: 2),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      // 자리표시 글자는 늘 같은 자리에 둔다 (없앴다 넣으면 입력칸 State 가 새로 만들어져 글자판 연결이 끊김)
                      IgnorePointer(
                        child: Text(
                          _tc.text.isEmpty ? placeholder : '',
                          style: ts.copyWith(color: const Color(0xFF8A8A8A)),
                          maxLines: 1,
                        ),
                      ),
                      // TextField 처럼 enabled 만 알려 준다(EditableText 의 semantics 노드에 합쳐짐) — 웹 접근성(semantics)이 켜져 있을 때
                      // 엔진이 입력 요소를 disabled 로 만들어 포커스가 안 들어가는 것을 막음
                      Semantics(
                        enabled: true,
                        child: EditableText(
                          controller: _tc,
                          focusNode: _fn,
                          style: ts,
                          cursorColor: const Color(0xFF7A3FD0),
                          backgroundCursorColor: const Color(0xFFBBBBBB),
                          keyboardType: TextInputType.text,
                          textInputAction: TextInputAction.done,
                          autocorrect: false,
                          enableSuggestions: false,
                          smartDashesType: SmartDashesType.disabled,
                          smartQuotesType: SmartQuotesType.disabled,
                          maxLines: 1,
                          inputFormatters: [LengthLimitingTextInputFormatter(30)],
                          onSubmitted: (_) => _requestTextJudge(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _PressButton(
              key: _okKey,
              minHeight: h,
              minWidth: 76,
              radius: 12,
              color: const Color(0xFFC0392B),
              shadow: const Color(0xFF6E1D14),
              shadowY: 3,
              label: '확인',
              onTap: _requestTextJudge,
              child: const Text(
                '확인',
                style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Color(0xFFFFFFFF)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Text(
          '입력칸을 눌러 글자를 쓰고 확인을 눌러요',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: Color(0xBFFFFFFF)),
        ),
      ],
    );
  }

  Widget _feedback(BoxConstraints cons) {
    final fb = sim.feedback!;
    // 0.2초 동안 커지며 나타남 (legacy g-code-breaker-pop)
    final p = ((ctx.elapsed - _fbAt) / 0.2).clamp(0.0, 1.0);
    final s = 0.6 + 0.4 * Curves.easeOut.transform(p);
    return Positioned(
      left: 12,
      right: 12,
      top: cons.maxHeight * 0.3,
      child: IgnorePointer(
        child: Opacity(
          opacity: p,
          child: Transform.scale(
            scale: s,
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 10),
              decoration: BoxDecoration(
                color: fb.ok ? const Color(0xF00A2814) : const Color(0xF03C0A0A),
                border: Border.all(color: fb.ok ? const Color(0xFF6FE39B) : const Color(0xFFFF8A80), width: 3),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  EmojiImage(fb.ok ? '🔓' : '🔒', size: 52),
                  const SizedBox(height: 4),
                  EmojiText(
                    fb.ok ? '정답! +${fb.gained}' : '아쉬워요! 정답: ${fb.shown}',
                    style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Color(0xFFFFFFFF)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 눌렀을 때 3px 내려가는 버튼 (legacy :active). 손을 뗄 때 누름 (legacy click).
class _PressButton extends StatefulWidget {
  const _PressButton({
    super.key,
    required this.child,
    required this.onTap,
    required this.label,
    required this.minHeight,
    this.minWidth = 0,
    this.radius = 12,
    this.color,
    this.gradient,
    required this.shadow,
    this.shadowY = 3,
  });
  final Widget child;
  final VoidCallback onTap;
  final String label;
  final double minHeight, minWidth, radius, shadowY;
  final Color? color;
  final List<Color>? gradient;
  final Color shadow;

  @override
  State<_PressButton> createState() => _PressButtonState();
}

class _PressButtonState extends State<_PressButton> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    return Semantics(
      button: true,
      label: w.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _set(true),
        onTapCancel: () => _set(false),
        onTapUp: (_) => _set(false),
        onTap: w.onTap,
        child: Transform.translate(
          offset: Offset(0, _down ? 3 : 0),
          child: Container(
            constraints: BoxConstraints(minHeight: w.minHeight, minWidth: w.minWidth),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: w.color,
              gradient: w.gradient == null
                  ? null
                  : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: w.gradient!),
              borderRadius: BorderRadius.circular(w.radius),
              boxShadow: _down ? null : [BoxShadow(color: w.shadow, offset: Offset(0, w.shadowY))],
            ),
            child: w.child,
          ),
        ),
      ),
    );
  }
}
