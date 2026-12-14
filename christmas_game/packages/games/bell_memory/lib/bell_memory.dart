/// 루돌프의 종소리 기억하기 (legacy games/bell_memory 를 Flutter 로 옮김).
///
/// 종이 차례로 반짝이며 소리를 내면 같은 차례로 누른다. 규칙·점수·결과 키는 [BellSim] (legacy 와 같음).
/// 화면은 위젯(버튼 격자)으로 그린다 — legacy 도 DOM 버튼이었고, 종 6개는 CustomPainter 보다 위젯이
/// 접근성(Semantics)·터치 영역 관리에 낫다. 소리는 game_kit 의 `ctx.sound.tone` (사용자가 [시작하기]를 누른 뒤에만).
library;

import 'dart:math' as math;

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';

import 'src/bell_sim.dart';
import 'src/emoji_text.dart';
import 'src/web_bridge.dart';

/// 프레임워크가 부르는 진입점.
MiniGame createGame() => BellMemoryGame();

const _muteKey = 'xmas_bell_mute'; // legacy 와 같은 localStorage 키

class BellMemoryGame extends MiniGame {
  late GameContext ctx;
  late BellSim sim;
  bool muted = false;
  void Function()? _stopLoop;

  @override
  Future<void> load(GameContext ctx) async {
    this.ctx = ctx;
    muted = localGet(_muteKey) == '1';
    sim = BellSim(
      settings: ctx.settings,
      rnd: ctx.random.next,
      now: () => ctx.elapsed,
      big: ctx.bigTouch,
      onTone: (i, ms) {
        if (!muted) ctx.sound.tone(kBells[i].tone, ms.round(), type: 'triangle', volume: 0.25);
      },
      onBuzz: () {
        if (!muted) ctx.sound.tone(140, 250, type: 'sawtooth', volume: 0.12);
      },
      onVibrate: ctx.vibrate,
      onHud: _hud,
      onComplete: () => ctx.finish(sim.score, sim.result()..remove('score')),
    );
    sim.load();
    ctx.hud(time: sim.timeLimit);
    ctx.setDebugTargets(() {
      if (sim.phase != 'input' || sim.inputIdx >= sim.expected.length) return const [];
      final c = _centersIn(_rootKey);
      final i = sim.expected[sim.inputIdx];
      return [if (i < c.length) c[i]];
    });
    exposeDebug('__bellDebug', _debugJson);
  }

  String _debugJson() {
    final c = <List<double>>[for (final o in _centersGlobal()) [o.dx, o.dy]];
    return '{"phase":"${sim.phase}","expected":${sim.expected},"sequence":${sim.seq.sublist(0, sim.len)},'
        '"len":${sim.len},"goal":${sim.goal},"lives":${sim.lives},"score":${sim.score},"ignoredTaps":${sim.ignoredTaps},'
        '"showCount":${sim.showCount},"muted":$muted,"reverse":${sim.isReverseRound},"silent":${sim.isSilentRound},'
        '"bells":${sim.nBells},"hintLit":${sim.hintLit.toList()},"size":$_bellSize,"centers":$c,"mute":${_muteCenterGlobal()}}';
  }

  void _hud() => ctx.hud(score: sim.score, text: sim.hudText);

  @override
  void start() {
    _stopLoop = ctx.loop((dt) {
      ctx.hud(time: sim.timeLeft);
      sim.frame();
    });
    sim.start();
  }

  @override
  void pause() => sim.pause();

  @override
  void resume() => sim.resume();

  @override
  void end() {
    sim.end();
    _stopLoop?.call();
    _stopLoop = null;
  }

  @override
  void destroy() => removeDebug('__bellDebug');

  // ---------------- 화면 ----------------
  final List<GlobalKey> _keys = List.generate(6, (_) => GlobalKey());
  final GlobalKey _muteKeyW = GlobalKey();
  final GlobalKey _rootKey = GlobalKey();
  double _bellSize = 0;

  /// 종 중심 (게임 영역 좌표) — 자동 테스트용.
  List<Offset> _centersGlobal() => _centersIn(null);

  /// 종 중심. [root] 가 있으면 그 위젯 기준(게임 영역 좌표), 없으면 화면 좌표.
  List<Offset> _centersIn(GlobalKey? root) {
    final anc = root?.currentContext?.findRenderObject();
    final out = <Offset>[];
    for (var i = 0; i < sim.nBells; i++) {
      final ro = _keys[i].currentContext?.findRenderObject() as RenderBox?;
      if (ro == null || !ro.attached) continue;
      out.add(ro.localToGlobal(ro.size.center(Offset.zero), ancestor: anc));
    }
    return out;
  }

  List<double>? _muteCenterGlobal() {
    final ro = _muteKeyW.currentContext?.findRenderObject() as RenderBox?;
    if (ro == null || !ro.attached) return null;
    final o = ro.localToGlobal(ro.size.center(Offset.zero));
    return [o.dx, o.dy];
  }

  void _toggleMute() {
    muted = !muted;
    localSet(_muteKey, muted ? '1' : '0');
    ctx.frame.tick();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: ctx.frame, builder: (context, _) => _view(context));

  Widget _view(BuildContext context) {
    return LayoutBuilder(builder: (context, cons) {
      final big = ctx.bigTouch;
      final minPx = big ? 96.0 : 72.0;
      final n = sim.nBells;
      // legacy layout(): 2~3열, 3열에 최소 크기가 안 들어가면 2열
      final w = cons.maxWidth - 24, h = cons.maxHeight - 170;
      const gap = 12.0;
      final cols = n == 4 ? 2 : (3 * minPx + 2 * gap <= w ? 3 : 2);
      final rows = (n / cols).ceil();
      var size = [(w - gap * (cols - 1)) / cols, (h - gap * (rows - 1)) / rows, 150.0].reduce((a, b) => a < b ? a : b).floorToDouble();
      if (size < minPx) size = minPx;
      _bellSize = size;
      final t = ctx.elapsed;
      final gridW = cols * size + (cols - 1) * gap;
      return Container(
        key: _rootKey,
        decoration: const BoxDecoration(
          gradient: RadialGradient(center: Alignment(0, -0.3), radius: 1.0, colors: [Color(0xFF1E4A80), Color(0xFF0B1830)]),
        ),
        child: Stack(children: [
          Positioned.fill(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              _banner(t, big, cons.maxWidth),
              const SizedBox(height: 18),
              // legacy CSS grid (repeat(cols, size)): 줄마다 왼쪽부터
              SizedBox(
                width: gridW,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  for (var r = 0; r < rows; r++) ...[
                    if (r > 0) const SizedBox(height: gap),
                    Row(children: [
                      for (var c = 0; c < cols && r * cols + c < n; c++) ...[
                        if (c > 0) const SizedBox(width: gap),
                        _bell(r * cols + c, size, t),
                      ],
                    ]),
                  ],
                ]),
              ),
            ]),
          ),
          Positioned(top: 8, right: 8, child: _muteButton(big)),
        ]),
      );
    });
  }

  Widget _banner(double t, bool big, double maxW) {
    final cls = sim.bannerCls;
    final (bg, fg) = switch (cls) {
      'watch' => (const Color(0x38FFD600), const Color(0xFFFFFFFF)),
      'go' => (const Color(0xFF2E7D32), const Color(0xFFFFFFFF)),
      'bad' => (const Color(0xFFB71C1C), const Color(0xFFFFFFFF)),
      'ok' || 'win' => (const Color(0xFFF9A825), const Color(0xFF3A2A00)),
      _ => (const Color(0x24FFFFFF), const Color(0xFFFFFFFF)),
    };
    // 'go' 는 1초 주기로 살짝 커졌다 작아짐 (legacy pulse)
    final pulse = cls == 'go' ? 1 + 0.05 * (0.5 - 0.5 * math.cos((t - sim.bannerAt) * 2 * math.pi)) : 1.0;
    return Transform.scale(
      scale: pulse,
      child: Container(
        constraints: BoxConstraints(minHeight: 56, maxWidth: maxW * 0.94),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
        alignment: Alignment.center,
        child: EmojiText(sim.bannerText,
            style: TextStyle(fontSize: big ? 27 : 24, fontWeight: FontWeight.w900, color: fg, height: 1.2), maxLines: 2),
      ),
    );
  }


  Widget _bell(int i, double size, double t) {
    final info = kBells[i];
    final lit = sim.lit.contains(i) || (sim.litUntil[i] ?? -1) > t;
    final hint = sim.hintLit.contains(i);
    var scale = 1.0;
    double dx = 0;
    if (lit) scale = 1.12;
    if (hint) scale = 1 + 0.15 * (0.5 - 0.5 * math.cos((t * 1000 % 350) / 350 * 2 * math.pi));
    final p = sim.pressAt[i];
    if (p != null && t - p < 0.18) scale *= 1 - 0.08 * (1 - ((t - p) / 0.09 - 1).abs());
    if (sim.wrongMark.contains(i)) {
      final w = (t - (sim.pressAt[i] ?? t));
      if (w < 0.4) dx = 8 * math.cos(w * 4 * math.pi / 0.2 + math.pi / 2);
    }
    final opacity = (lit || hint) ? 1.0 : (sim.showing ? 0.45 : 0.62);
    return Semantics(
      button: true,
      label: info.name,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) {
          if (ctx.isPlaying) sim.press(i);
          ctx.frame.tick();
        },
        child: SizedBox(
          key: _keys[i],
          width: size,
          height: size,
          child: Transform.translate(
            offset: Offset(dx, 0),
            child: Transform.scale(
              scale: scale,
              child: Opacity(
                opacity: opacity,
                child: Container(
                  decoration: BoxDecoration(
                    color: Color(info.color),
                    borderRadius: BorderRadius.circular(size * 0.26),
                    border: Border.all(color: (lit || hint) ? const Color(0xFFFFFFFF) : const Color(0x8CFFFFFF), width: 4),
                    boxShadow: hint
                        ? const [BoxShadow(color: Color(0xFFFFD600), spreadRadius: 6), BoxShadow(color: Color(0xFFFFD600), blurRadius: 30, spreadRadius: 12)]
                        : lit
                            ? [
                                const BoxShadow(color: Color(0xFFFFFFFF), spreadRadius: 6),
                                if (!ctx.lowFx) const BoxShadow(color: Color(0xD9FFFFFF), blurRadius: 34, spreadRadius: 14),
                              ]
                            : const [BoxShadow(color: Color(0x59000000), offset: Offset(0, 6))],
                  ),
                  alignment: Alignment.center,
                  child: EmojiImage(info.icon, size: size * 0.5),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _muteButton(bool big) {
    final s = big ? 64.0 : 52.0;
    return Semantics(
      button: true,
      label: '소리 켜기/끄기',
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _toggleMute(),
        child: Container(
          key: _muteKeyW,
          width: s,
          height: s,
          decoration: BoxDecoration(color: const Color(0x2EFFFFFF), borderRadius: BorderRadius.circular(14)),
          alignment: Alignment.center,
          child: EmojiImage(muted ? '🔇' : '🔊', size: 28),
        ),
      ),
    );
  }
}
