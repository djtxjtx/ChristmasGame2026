/// 크리스마스 타자 마법 (legacy games/typing_magic 를 Flutter 로 옮김).
///
/// 규칙·점수·결과 키는 [TypingSim] (legacy 와 같음). 화면은 위젯.
/// 키보드 모드의 입력칸은 Flutter [EditableText] (휴대폰 글자판). 한글 조합(IME) 처리는 legacy 와 같은 원칙:
///  * 조합 중에는 자동 판정(autoCheck)하지 않는다 — 조합이 끝난 값만 비교.
///  * [확인] 버튼 → 바로 판정 (조합 중 글자 포함 — legacy onOkClick 과 같음).
///  * 조합 중에 완료 키(Enter) → 조합이 끝나면 판정(pendingSubmit). 400ms 안에 안 끝나면 그때 값으로 판정(legacy 에 없는 안전장치).
///  * 판정 뒤 조합 중이었으면 입력칸 연결을 끊었다가 다시 연다(지운 글자가 IME 에서 되살아나지 않게 — legacy clearInput).
/// 글자 블록 모드는 입력칸을 만들지 않으므로 휴대폰 글자판이 뜨지 않는다.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'src/emoji_text.dart';
import 'src/tm_sim.dart';
import 'src/web_bridge.dart';

/// 프레임워크가 부르는 진입점.
MiniGame createGame() => TypingMagicGame();

class TypingMagicGame extends MiniGame {
  late GameContext ctx;
  late TypingSim sim;
  void Function()? _stopLoop;

  final _tc = TextEditingController();
  final _fn = FocusNode(debugLabel: 'tm-input');
  bool _pendingSubmit = false;
  bool _wasComposing = false;
  String _lastText = '';
  Timer? _fallback;
  Timer? _refocusTimer;
  bool _kb = false;

  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    sim = TypingSim(
      settings: ctx.settings,
      rnd: ctx.random.next,
      now: () => ctx.elapsed,
      big: ctx.bigTouch,
      fxOn: () => !ctx.lowFx && !_kb,
      onHud: ({int? score, double? time, String? text}) => ctx.hud(score: score, time: time, text: text),
      onVibrate: ctx.vibrate,
      onChange: () => ctx.frame.tick(),
      onComplete: () {
        _fn.unfocus();
        ctx.finish(sim.score, {
          'correct': sim.correct,
          'answered': sim.answered,
          'accuracy': sim.result()['accuracy']!,
        });
      },
    );
    sim.load();
    _tc.addListener(_onText);
    _unhookIme = onImeCompositionEnd(_onDomCompositionEnd);
    _unhookBlur = onDomInputBlur(_onDomInputBlur);
    ctx.setDebugTargets(_targets);
    exposeDebug('__typingDebug', _debugJson);
  }

  @override
  void start() {
    _stopLoop = ctx.loop((dt) {
      sim.tick();
      ctx.frame.tick();
    });
    sim.start();
  }

  @override
  void pause() {
    sim.pause();
    _pendingSubmit = false;
    _fallback?.cancel();
    _fn.unfocus();
  }

  @override
  void resume() => sim.resume();

  @override
  void end() {
    sim.end();
    _stopLoop?.call();
    _stopLoop = null;
    _fallback?.cancel();
    _fn.unfocus();
  }

  @override
  void destroy() {
    removeDebug('__typingDebug');
    _unhookIme?.call();
    _unhookBlur?.call();
    _fallback?.cancel();
    _refocusTimer?.cancel();
    _tc.dispose();
    _fn.dispose();
  }

  // ---------------- 글자 입력 (한글 조합 안전) ----------------
  /// 조합 중: Flutter 가 알려 주는 조합 범위 또는 브라우저 compositionstart~end (접근성이 켜진 웹에서는 앞의 것이 오지 않음)
  static bool _isComposing(TextEditingValue v) => (v.composing.isValid && !v.composing.isCollapsed) || imeComposing;

  void Function()? _unhookIme;
  void Function()? _unhookBlur;

  /// 브라우저 입력 요소의 포커스가 빠졌는데 FocusNode 는 포커스로 남은 경우(접근성 켜짐 + 버튼 누름) FocusNode 를 맞추고,
  /// 키보드 모드로 치는 중이면 다시 포커스한다 (legacy: [확인]을 눌러도 글자판이 닫히지 않음).
  void _onDomInputBlur() {
    Timer(const Duration(milliseconds: 50), () {
      if (domTextInputFocused || !_fn.hasFocus) return;
      _fn.unfocus();
      _refocusTimer?.cancel();
      if (sim.started && !sim.ended && !sim.blocks && !ctx.isPaused) {
        _refocusTimer = Timer(const Duration(milliseconds: 100), _refocus);
      }
    });
  }

  /// 브라우저 compositionend: 조합 중 완료 키를 눌렀으면 판정, 아니면 자동 판정 (legacy onCompEnd)
  void _onDomCompositionEnd() {
    Timer.run(() {
      if (sim.ended || sim.blocks) return;
      _wasComposing = false;
      if (_pendingSubmit) {
        _pendingSubmit = false;
        _fallback?.cancel();
        _submit();
      } else if (!_isComposing(_tc.value) && sim.autoCheck(_tc.text)) {
        _clearInput(false);
      }
    });
  }

  void _onText() {
    final v = _tc.value;
    final comp = _isComposing(v);
    final ended = _wasComposing && !comp;
    _wasComposing = comp;
    final changed = v.text != _lastText;
    _lastText = v.text;
    if (comp) return; // 조합 중에는 판정하지 않음
    if (ended && _pendingSubmit) {
      _pendingSubmit = false;
      _fallback?.cancel();
      Timer.run(_submit); // legacy setTimeout(submitWord, 0)
      return;
    }
    if (ended || changed) {
      if (sim.autoCheck(v.text)) _clearInput(false);
    }
  }

  /// [확인] 버튼: 바로 판정 (legacy onOkClick)
  void _okTap() {
    if (ctx.isPaused) return;
    _submit();
  }

  /// 완료 키(Enter)
  void _requestSubmit() {
    if (sim.blocks || !sim.started || sim.ended || ctx.isPaused) return;
    if (_isComposing(_tc.value)) {
      _pendingSubmit = true;
      _fallback?.cancel();
      _fallback = Timer(const Duration(milliseconds: 400), () {
        if (_pendingSubmit && !sim.ended) {
          _pendingSubmit = false;
          _submit();
        }
      });
      return;
    }
    _submit();
  }

  void _submit() {
    _pendingSubmit = false;
    final composing = _isComposing(_tc.value);
    final r = sim.submitWord(_tc.text);
    if (r == 'judged') {
      _clearInput(composing);
    } else if (r == 'empty') {
      _refocus();
    }
  }

  void _clearInput(bool composing) {
    if (composing) {
      // 조합 중에 지우면 일부 안드로이드 글자판이 이전 글자를 되살린다 → 연결을 끊고 지운 뒤 다시 포커스
      _fn.unfocus();
      _tc.value = TextEditingValue.empty;
      // 같은 프레임(또는 바로 다음 프레임)에 다시 포커스하면 웹 엔진의 semantics 입력 요소가 다시 붙지 않아
      // (Flutter 는 포커스라고 알지만 DOM 입력 요소는 포커스 없음) 글자가 들어오지 않는다 → 프레임 몇 개 뒤에 다시 포커스
      _refocusTimer?.cancel();
      if (!sim.ended) _refocusTimer = Timer(const Duration(milliseconds: 100), _refocus);
    } else {
      _tc.value = TextEditingValue.empty;
    }
    _wasComposing = false;
    _lastText = '';
  }

  void _refocus() {
    if (!sim.ended && !sim.blocks && !ctx.isPaused && !_fn.hasFocus) _fn.requestFocus();
  }

  void _begin() {
    if (!ctx.isPlaying) return;
    if (!sim.begin()) return;
    _tc.value = TextEditingValue.empty;
    _fn.requestFocus(); // 사용자 터치 안에서 포커스 → 휴대폰 글자판
  }

  void _switch() {
    if (!ctx.isPlaying) return;
    _pendingSubmit = false;
    _fallback?.cancel();
    if (sim.switchToBlocks()) {
      _fn.unfocus();
      _tc.value = TextEditingValue.empty;
    }
  }

  // ---------------- 자동 테스트 창구 ----------------
  final _rootKey = GlobalKey();
  final _inputKey = GlobalKey();
  final _okKey = GlobalKey();
  final _startKey = GlobalKey();
  final _switchKey = GlobalKey();
  final _switch2Key = GlobalKey();
  final _picKey = GlobalKey();
  final List<GlobalKey> _blockKeys = List.generate(24, (_) => GlobalKey());

  Rect? _rect(GlobalKey k, [GlobalKey? root]) {
    final ro = k.currentContext?.findRenderObject() as RenderBox?;
    if (ro == null || !ro.attached) return null;
    final anc = root?.currentContext?.findRenderObject();
    return ro.localToGlobal(Offset.zero, ancestor: anc) & ro.size;
  }

  List<Offset> _targets() {
    if (sim.ended || ctx.isPaused) return const [];
    if (!sim.blocks) {
      if (!sim.started) {
        final r = _rect(_startKey, _rootKey);
        return [if (r != null) r.center];
      }
      return const [];
    }
    if (sim.bDone || sim.idx < 0 || sim.idx >= sim.k) return const [];
    final want = sim.syl(sim.word)[sim.bPos];
    for (var i = 0; i < sim.blockList.length && i < _blockKeys.length; i++) {
      final b = sim.blockList[i];
      if (!b.used && b.ch == want) {
        final r = _rect(_blockKeys[i], _rootKey);
        return [if (r != null) r.center];
      }
    }
    return const [];
  }

  /// 입력칸 글자 (자동 테스트용)
  String get debugText => _tc.text;

  /// 지금 화면의 누르는 곳 중 가장 작은 변 (px). 자동 테스트용.
  double debugMinTarget() {
    var m = double.infinity;
    for (final k in [_inputKey, _okKey, _startKey, _switchKey, _switch2Key, ..._blockKeys]) {
      final r = _rect(k);
      if (r == null) continue;
      m = math.min(m, math.min(r.width, r.height));
    }
    return m;
  }

  String _debugJson() {
    List<double>? rr(GlobalKey k) {
      final r = _rect(k);
      return r == null ? null : [r.left, r.top, r.width, r.height];
    }

    final mt = debugMinTarget();
    return jsonEncode({
      'mode': sim.blocks ? 'blocks' : 'keyboard',
      'switched': sim.switched,
      'allowBlocks': sim.allowBlocks,
      'picture': sim.picture,
      'big': sim.big,
      'idx': sim.idx,
      'K': sim.k,
      'word': sim.idx >= 0 && sim.idx < sim.k ? sim.word : null,
      'shownWord': sim.wordShown,
      'pic': sim.pic,
      'pos': sim.bPos,
      'mistakes': sim.bMist,
      'score': sim.score,
      'total': sim.total,
      'answered': sim.answered,
      'correct': sim.correct,
      'started': sim.started,
      'hasInput': !sim.blocks,
      'text': _tc.text,
      'composing': _isComposing(_tc.value),
      'pending': _pendingSubmit,
      'focused': _fn.hasFocus,
      'fb': sim.fbText,
      'kb': _kb,
      'input': rr(_inputKey),
      'ok': rr(_okKey),
      'start': rr(_startKey),
      'switch': rr(_switchKey) ?? rr(_switch2Key),
      'picRect': rr(_picKey),
      'blocks': sim.blocks
          ? [
              for (var i = 0; i < sim.blockList.length && i < _blockKeys.length; i++)
                {
                  't': sim.blockList[i].ch,
                  'used': sim.blockList[i].used,
                  'help': sim.blockList[i].help,
                  'r': rr(_blockKeys[i]),
                },
            ]
          : null,
      'minTarget': mt.isFinite ? mt : null,
    });
  }

  // ---------------- 화면 ----------------
  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: ctx.frame, builder: (context, _) => _view(context));

  Widget _view(BuildContext context) {
    return LayoutBuilder(
      builder: (context, cons) {
        // legacy keepVisible(): 글자판이 화면을 가리거나 높이가 360px 미만이면 'kb' (장식 숨김·카드 작게)
        final inset = MediaQuery.maybeViewInsetsOf(context)?.bottom ?? 0;
        _kb = (!sim.blocks && _fn.hasFocus && inset > 0) || cons.maxHeight < 360;
        final big = ctx.bigTouch;
        return Container(
          key: _rootKey,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF18305E), Color(0xFF2B1A4F)],
            ),
          ),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                // 위에서부터 [위 줄] [낱말 카드] [입력칸·안내 / 글자 블록] [장식]. 블록·버튼 크기는 그대로 두고
                // 자리가 모자라면 낱말 카드를 줄인다 (legacy 는 넘치는 부분이 잘림). 장식은 남는 자리만 쓴다.
                child: CustomMultiChildLayout(
                  delegate: _TmLayout(),
                  children: [
                    LayoutId(id: _Slot.top, child: _top()),
                    LayoutId(
                      id: _Slot.card,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.topCenter,
                        child: SizedBox(width: cons.maxWidth - 24, child: _card()),
                      ),
                    ),
                    LayoutId(
                      id: _Slot.rest,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!sim.blocks) ...[
                            _form(big),
                            const SizedBox(height: 8),
                            _fb(),
                            if (sim.allowBlocks) ...[
                              const SizedBox(height: 8),
                              _switchButton(_switchKey, big, wide: true),
                            ],
                          ] else ...[
                            _fb(),
                            const SizedBox(height: 8),
                            _blocks(big),
                          ],
                        ],
                      ),
                    ),
                    LayoutId(id: _Slot.deco, child: _kb ? const SizedBox.shrink() : _deco()),
                  ],
                ),
              ),
              if (!sim.blocks && !sim.started) Positioned.fill(child: _startBox(big)),
            ],
          ),
        );
      },
    );
  }

  Widget _top() => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text('낱말 ${sim.topIdx} / ${sim.k}', style: const TextStyle(fontSize: 15, color: Color(0xFFCFE0FF))),
      Text(sim.topR, style: const TextStyle(fontSize: 15, color: Color(0xFFCFE0FF))),
    ],
  );

  Widget _card() {
    final w = sim.wordShown;
    final n = w.runes.length;
    final long = n > 7, xlong = n > 14;
    final double fs;
    double ls = 0;
    if (sim.blocks) {
      fs = xlong ? 22 : (long ? 30 : 44);
      ls = xlong ? 0 : (long ? 1 : 4);
    } else {
      fs = xlong ? 20 : (long ? (_kb ? 22 : 26) : (_kb ? 28 : 34));
    }
    final pic = sim.pic;
    return Container(
      padding: EdgeInsets.symmetric(vertical: _kb ? 8 : 14, horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0x1FFFFFFF),
        border: Border.all(color: const Color(0x59FFFFFF), width: 2),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          EmojiText(sim.label, style: const TextStyle(fontSize: 13, color: Color(0xFFFFE27A))),
          const SizedBox(height: 4),
          if (pic.isNotEmpty)
            Padding(
              key: _picKey,
              padding: const EdgeInsets.only(top: 2, bottom: 4),
              child: ExcludeSemantics(child: EmojiImage(pic, size: _kb ? 40 : 70)),
            ),
          EmojiText(
            w,
            style: TextStyle(
              fontSize: fs,
              fontWeight: FontWeight.w800,
              height: xlong ? 1.35 : 1.25,
              letterSpacing: ls,
              color: const Color(0xFFFFFFFF),
            ),
          ),
          if (sim.blocks) ...[const SizedBox(height: 8), _slots()],
        ],
      ),
    );
  }

  Widget _slots() {
    final t = sim.slots;
    final many = t.length > 6;
    final s = many ? 36.0 : 52.0, h = many ? 40.0 : 52.0;
    final filled = sim.bDone ? t.length : sim.bPos;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        for (var i = 0; i < t.length; i++)
          Container(
            width: s,
            height: h,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: i < filled ? const Color(0x267DFFB0) : null,
              border: Border.all(
                color: i < filled ? const Color(0xFF7DFFB0) : const Color(0x8CFFFFFF),
                width: many ? 2 : 3,
              ),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              i < filled ? t[i] : '',
              style: TextStyle(fontSize: many ? 22 : 30, fontWeight: FontWeight.w800, color: const Color(0xFF7DFFB0)),
            ),
          ),
      ],
    );
  }

  Widget _form(bool big) {
    final h = big ? 64.0 : 54.0;
    const ts = TextStyle(fontSize: 22, color: Color(0xFF222222), height: 1.2);
    final enabled = sim.started && !sim.ended;
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (enabled && !ctx.isPaused) _fn.requestFocus();
            },
            child: Container(
              key: _inputKey,
              height: h,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                color: enabled ? const Color(0xFFFFFFFF) : const Color(0xFFD9DCE6),
                border: Border.all(color: enabled ? const Color(0xFFFFD23F) : const Color(0xFF99AAAA), width: 3),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Stack(
                alignment: Alignment.centerLeft,
                children: [
                  // 자리표시 글자는 늘 같은 자리에 둔다 (없앴다 넣으면 입력칸 State 가 새로 만들어져 글자판 연결이 끊김)
                  IgnorePointer(
                    child: Text(
                      _tc.text.isEmpty ? '여기에 써요' : '',
                      style: ts.copyWith(color: const Color(0xFF8A8A8A)),
                      maxLines: 1,
                    ),
                  ),
                  IgnorePointer(
                    ignoring: !enabled,
                    // TextField 처럼 enabled 만 알려 준다(EditableText 의 semantics 노드에 합쳐짐) — 웹 접근성(semantics)이 켜져 있을 때
                    // 엔진이 입력 요소를 disabled 로 만들어 포커스가 안 들어가는 것을 막음
                    // enabled·readOnly 는 바꾸지 않는다: 포커스 요청과 같은 프레임에 설정이 바뀌면 웹 엔진이
                    // (semantics 입력 요소가 붙기 전) TextInput.updateConfig 에서 null 오류를 낸다. 시작 전에는
                    // IgnorePointer 로 막고 포커스를 주지 않는다.
                    child: Semantics(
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
                        inputFormatters: [LengthLimitingTextInputFormatter(60)],
                        // 게임 영역 다른 곳을 눌러도 글자판을 닫지 않음 (legacy: [확인] pointerdown preventDefault)
                        onTapOutside: (_) {},
                        // 완료 키: 글자판을 닫지 않고 조합도 그대로 둔다 (legacy Enter preventDefault) → 조합이 끝나면 판정
                        onEditingComplete: () {},
                        onSubmitted: (_) => _requestSubmit(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        _Btn(
          key: _okKey,
          label: '확인',
          minHeight: h,
          minWidth: 76,
          radius: 14,
          color: enabled ? const Color(0xFF2ECC71) : const Color(0xFF6C7488),
          onTap: enabled ? _okTap : null,
          child: const Text(
            '확인',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Color(0xFFFFFFFF)),
          ),
        ),
      ],
    );
  }

  Widget _fb() {
    final c = switch (sim.fbCls) {
      'good' => const Color(0xFF7DFFB0),
      'mid' => const Color(0xFFFFE27A),
      'bad' => const Color(0xFFFF9A9A),
      _ => const Color(0xFFFFFFFF),
    };
    return Semantics(
      liveRegion: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 26),
        child: EmojiText(
          sim.fbText,
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c),
        ),
      ),
    );
  }

  Widget _switchButton(GlobalKey key, bool big, {required bool wide}) {
    final enabled = !sim.ended;
    final h = big ? 64.0 : (_kb ? 48.0 : 56.0);
    return _Btn(
      key: key,
      label: '글자 블록으로 하기',
      minHeight: h,
      minWidth: wide ? double.infinity : 220,
      radius: 28,
      color: enabled ? const Color(0xFFFF8A3D) : const Color(0xFF6C7488),
      border: const Color(0xFFFFFFFF),
      onTap: enabled ? _switch : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: EmojiText(
          '🧩 글자 블록으로 하기',
          style: TextStyle(
            fontSize: _kb && !big ? 17 : 20,
            fontWeight: FontWeight.w800,
            color: const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );
  }

  Widget _blocks(bool big) {
    final cols = sim.blockCols;
    final list = sim.blockList;
    final tNow = ctx.elapsed;
    return LayoutBuilder(
      builder: (context, cons) {
        const gap = 12.0;
        final w = cons.maxWidth - 12;
        final bw = math.max(64.0, (w - gap * (cols - 1)) / cols);
        final bh = big ? 80.0 : 76.0;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [for (var i = 0; i < list.length && i < _blockKeys.length; i++) _block(i, list[i], bw, bh, tNow)],
          ),
        );
      },
    );
  }

  Widget _block(int i, TmBlock b, double w, double h, double tNow) {
    final shakeT = b.shakeAt >= 0 ? tNow - b.shakeAt : 99.0;
    final shaking = shakeT < 0.45;
    var dx = 0.0, rot = 0.0;
    if (shaking) {
      final p = shakeT / 0.45;
      dx = 10 * math.sin(p * 2 * math.pi * 2) * (1 - p);
      rot = 0.07 * math.sin(p * 2 * math.pi * 2) * (1 - p);
    }
    final helpGlow = b.help && !b.used ? 0.5 - 0.5 * math.cos(tNow * 2 * math.pi) : 0.0;
    final bg = b.used
        ? const Color(0xFF4A5A7A)
        : (shaking
              ? const Color(0xFFFFB3B3)
              : (b.help
                    ? Color.lerp(const Color(0xFFFFF7E0), const Color(0xFFFFF3A8), helpGlow)!
                    : const Color(0xFFFFF7E0)));
    return Semantics(
      button: true,
      label: '글자 ${b.ch}',
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) {
          if (!ctx.isPlaying) return;
          sim.blockDown(i);
        },
        child: SizedBox(
          key: _blockKeys[i],
          width: w,
          height: h,
          child: Transform.translate(
            offset: Offset(dx, 0),
            child: Transform.rotate(
              angle: rot,
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    if (b.help && !b.used) BoxShadow(color: const Color(0xFFFFD23F), spreadRadius: 8 * helpGlow),
                    if (!b.used) const BoxShadow(color: Color(0xFFC9A227), offset: Offset(0, 5)),
                  ],
                ),
                child: Text(
                  b.ch,
                  style: TextStyle(
                    fontSize: 38,
                    fontWeight: FontWeight.w800,
                    color: b.used ? const Color(0xFF9FB0D0) : const Color(0xFF3A2A00),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _deco() {
    final tNow = ctx.elapsed;
    return LayoutBuilder(
      builder: (context, cons) {
        final size = sim.blocks ? 48.0 : 72.0;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Center(child: EmojiImage('🎄', size: math.min(size * 1.15, math.max(0, cons.maxHeight)))),
            for (final s in sim.sparks)
              if (tNow - s.at < 0.9)
                Positioned(
                  left: cons.maxWidth * s.left / 100 - 16,
                  top:
                      cons.maxHeight * s.top / 100 -
                      16 -
                      90 * Curves.easeOut.transform(((tNow - s.at) / 0.9).clamp(0.0, 1.0)),
                  child: Opacity(
                    opacity: 1 - Curves.easeOut.transform(((tNow - s.at) / 0.9).clamp(0.0, 1.0)),
                    child: Transform.scale(
                      scale: 0.6 + 0.7 * Curves.easeOut.transform(((tNow - s.at) / 0.9).clamp(0.0, 1.0)),
                      child: EmojiImage(s.emoji, size: 32),
                    ),
                  ),
                ),
          ],
        );
      },
    );
  }

  Widget _startBox(bool big) {
    return Container(
      color: const Color(0xE00A1432),
      padding: const EdgeInsets.all(20),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            '낱말을 보고 휴대폰 키보드로 똑같이 써요.\n정확하고 빠를수록 마법이 강해져요!',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 17, height: 1.5, color: Color(0xFFDFE8FF)),
          ),
          const SizedBox(height: 16),
          _Btn(
            key: _startKey,
            label: '마법 시작',
            minHeight: big ? 72 : 64,
            minWidth: 220,
            radius: 32,
            color: const Color(0xFFFFD23F),
            onTap: ctx.isPlaying ? _begin : null,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: EmojiText(
                '✨ 마법 시작!',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Color(0xFF3A2A00)),
              ),
            ),
          ),
          if (sim.allowBlocks) ...[const SizedBox(height: 16), _switchButton(_switch2Key, big, wide: false)],
        ],
      ),
    );
  }
}

enum _Slot { top, card, rest, deco }

/// 세로 배치: 위 줄 → 카드(남는 자리까지, 넘치면 FittedBox 가 줄임) → 입력·블록(제 크기) → 장식(남는 자리).
class _TmLayout extends MultiChildLayoutDelegate {
  static const gap = 8.0;
  @override
  void performLayout(Size size) {
    final w = BoxConstraints.tightFor(width: size.width);
    final top = layoutChild(_Slot.top, w.copyWith(minHeight: 0, maxHeight: size.height));
    final rest = layoutChild(
      _Slot.rest,
      BoxConstraints(minWidth: size.width, maxWidth: size.width, maxHeight: size.height),
    );
    final room = math.max(0.0, size.height - top.height - rest.height - 3 * gap);
    final card = layoutChild(_Slot.card, BoxConstraints(minWidth: size.width, maxWidth: size.width, maxHeight: room));
    final decoH = math.max(0.0, room - card.height);
    layoutChild(_Slot.deco, BoxConstraints.tightFor(width: size.width, height: decoH));
    var y = 0.0;
    positionChild(_Slot.top, Offset(0, y));
    y += top.height + gap;
    positionChild(_Slot.card, Offset(0, y));
    y += card.height + gap;
    positionChild(_Slot.rest, Offset(0, y));
    y += rest.height + gap;
    positionChild(_Slot.deco, Offset(0, y));
  }

  @override
  bool shouldRelayout(_TmLayout oldDelegate) => false;
}

/// 버튼 (손을 뗄 때 누름 — legacy click)
class _Btn extends StatelessWidget {
  const _Btn({
    super.key,
    required this.child,
    required this.onTap,
    required this.label,
    required this.minHeight,
    this.minWidth = 0,
    this.radius = 12,
    required this.color,
    this.border,
  });
  final Widget child;
  final VoidCallback? onTap;
  final String label;
  final double minHeight, minWidth, radius;
  final Color color;
  final Color? border;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: minHeight, minWidth: minWidth == double.infinity ? 0 : minWidth),
          width: minWidth == double.infinity ? double.infinity : null,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(radius),
            border: border == null ? null : Border.all(color: border!, width: 3),
          ),
          child: child,
        ),
      ),
    );
  }
}
