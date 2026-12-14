// GameHost — 학생 웹이 `/#/play/<id>` 에 붙이는 단 하나의 위젯.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../backend.dart';
import '../clock.dart';
import '../controller.dart';
import '../phase.dart';
import '../platform/platform.dart' as platform;
import '../registry.dart';
import '../retry_queue.dart';
import 'ui.dart';
import 'views.dart';

/// 게임 한 판의 전체 화면: 소개(그림 카드) → 카운트다운 → 게임 → 일시정지 → 결과.
///
/// ```dart
/// GameHost(
///   gameId: id,                       // DB games.id (NFC 태그가 연결한 게임)
///   preview: false,                   // 관리자 테스트 플레이면 true (기록·보상 없음)
///   backend: myHttpBackend,           // GameBackend 구현 (legacy 와 같은 JSON)
///   registry: gameRegistry,           // 생성된 lib/src/generated/game_registry.g.dart
///   onExit: () => context.go('/map'),
///   onPhaseChanged: (chrome) => noticeBar.visible = chrome.showNotices,
/// )
/// ```
class GameHost extends StatefulWidget {
  const GameHost({
    super.key,
    required this.gameId,
    required this.preview,
    required this.backend,
    required this.registry,
    this.difficulty,
    this.mode,
    this.onExit,
    this.onLoginRequired,
    this.onPhaseChanged,
    this.helpButtonBuilder,
    this.slotBuilder,
    this.emojiBuilder,
    this.textBuilder,
    this.helpLang,
    this.resultQueue,
    this.seed,
    this.lowFx,
    this.countdownSeconds = 3,
    this.fontFamily,
    this.onController,
    this.timeSource,
  });

  /// DB 게임 ID (`/api/play/<gameId>/info`).
  final String gameId;

  /// 관리자 테스트 플레이 (`?preview=1`).
  final bool preview;
  final GameBackend backend;
  final GameRegistry registry;

  /// 미리보기 쿼리 `?difficulty=lvN` · `?mode=assist|challenge` (학생 플레이에서는 null).
  final String? difficulty;
  final String? mode;

  /// [미션 지도로]·[✕ 그만하기] 후. (legacy: /map, 미리보기는 /admin)
  final VoidCallback? onExit;

  /// 서버가 login_required 를 돌려줄 때 (로그인 화면으로 보내기).
  final VoidCallback? onLoginRequired;

  /// 단계가 바뀔 때마다 — 앱은 이것으로 공지 띠·도와주세요 버튼을 보이거나 숨긴다.
  final ValueChanged<GameChrome>? onPhaseChanged;

  /// '🙋 선생님 도와주세요' 버튼 (소개·일시정지·결과·안내 화면 안에 넣는다. 게임 조작 중에는 넣지 않는다).
  /// [phase] 로 화면(소개·일시정지·결과·안내)을 구분할 수 있다.
  final Widget Function(BuildContext context, GamePhase phase)? helpButtonBuilder;

  /// 홍보 슬롯 (`game_intro`, `game_result`). 미리보기에서는 쓰지 않는다.
  final SlotBuilder? slotBuilder;

  /// 이모지를 앱의 이미지로 그리고 싶을 때 (기본: 글자).
  final EmojiBuilder? emojiBuilder;

  /// 프레임워크 화면 글자를 앱의 글자 위젯으로 (예: 이모지를 그림으로 섞어 그리는 CGText).
  final TextBuilder? textBuilder;

  /// 도움말 언어 ko | ru | zh (기본: 기기 localStorage 'xmas_help_lang', 없으면 ko).
  final ValueListenable<String>? helpLang;

  /// 미전송 결과 보관함 (기본: localStorage).
  final ResultQueue? resultQueue;

  /// 난수 시드 고정 (하네스·테스트).
  final int? seed;

  /// 저사양 모드 강제 (기본: 기기 설정·CPU 로 판단).
  final bool? lowFx;
  final double countdownSeconds;

  /// 프레임워크 글자 글꼴 (기본: 앱 DefaultTextStyle 상속).
  final String? fontFamily;

  /// 컨트롤러가 만들어지면 (하네스·테스트에서 상태를 읽을 때).
  final ValueChanged<GameSessionController>? onController;

  @visibleForTesting
  final TimeSource? timeSource;

  @override
  State<GameHost> createState() => _GameHostState();
}

class _GameHostState extends State<GameHost> with SingleTickerProviderStateMixin {
  late GameSessionController c;
  late final Ticker _ticker;
  double _tickerBase = 0, _tickerLast = 0;
  GamePhase? _lastPhase;
  bool _confirmQuit = false;
  void Function()? _unHidden;
  void Function()? _unOnline;
  AppLifecycleListener? _life;
  final GlobalKey _areaKey = GlobalKey(debugLabel: 'cg-game-area');

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((d) {
      _tickerLast = d.inMicroseconds / 1e6;
      c.frame(_tickerBase + _tickerLast);
    });
    _create();
    _unHidden = platform.onPageHidden((_) => c.pause('다른 화면으로 이동해서 게임이 멈췄어요'));
    _life = AppLifecycleListener(
      onHide: () => c.pause('다른 화면으로 이동해서 게임이 멈췄어요'),
      onPause: () => c.pause('다른 화면으로 이동해서 게임이 멈췄어요'),
    );
  }

  void _create() {
    c = GameSessionController(
      gameId: widget.gameId,
      preview: widget.preview,
      backend: widget.backend,
      registry: widget.registry,
      difficulty: widget.difficulty,
      mode: widget.mode,
      queue: widget.resultQueue,
      seed: widget.seed,
      lowFx: widget.lowFx,
      countdownSeconds: widget.countdownSeconds,
      now: widget.timeSource,
      onLoginRequired: widget.onLoginRequired,
    );
    c.addListener(_onChange);
    c.stageOrigin = () {
      final rb = _areaKey.currentContext?.findRenderObject();
      return rb is RenderBox && rb.attached ? rb.localToGlobal(Offset.zero) : Offset.zero;
    };
    _unOnline = c.queue.flushWhenOnline(widget.backend);
    widget.onController?.call(c);
    c.loadInfo();
  }

  @override
  void didUpdateWidget(GameHost old) {
    super.didUpdateWidget(old);
    if (old.gameId != widget.gameId || old.preview != widget.preview) {
      _disposeController();
      _lastPhase = null;
      _create();
    }
  }

  void _onChange() {
    if (!mounted) return;
    final p = c.phase;
    if (p != _lastPhase) {
      _lastPhase = p;
      if (p != GamePhase.paused) _confirmQuit = false;
      widget.onPhaseChanged?.call(GameChrome(p, preview: widget.preview));
    }
    if (c.needsFrames && !_ticker.isActive) {
      _ticker.start();
    } else if (!c.needsFrames && _ticker.isActive) {
      _tickerBase += _tickerLast;
      _tickerLast = 0;
      _ticker.stop();
    }
    setState(() {});
  }

  void _disposeController() {
    c.removeListener(_onChange);
    _unOnline?.call();
    if (_ticker.isActive) _ticker.stop();
    c.dispose();
  }

  @override
  void dispose() {
    _unHidden?.call();
    _life?.dispose();
    _disposeController();
    _ticker.dispose();
    platform.cancelSpeech();
    super.dispose();
  }

  void _quit() {
    if (c.session == null) {
      widget.onExit?.call();
      return;
    }
    if (c.phase == GamePhase.playing || c.phase == GamePhase.countdown) c.pause('나가기');
    setState(() => _confirmQuit = true);
  }

  Future<void> _quitConfirmed() async {
    setState(() => _confirmQuit = false);
    await c.abandon();
    widget.onExit?.call();
  }

  String get _lang {
    final v = widget.helpLang?.value ?? platform.deviceHelpLang() ?? 'ko';
    return (v == 'ru' || v == 'zh') ? v : 'ko';
  }

  Widget? _help(BuildContext context) => widget.preview ? null : widget.helpButtonBuilder?.call(context, c.phase);

  @override
  Widget build(BuildContext context) {
    final viewport = MediaQuery.sizeOf(context);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) c.setViewport(viewport);
    });
    Widget body = switch (c.phase) {
      GamePhase.loadingInfo => Container(color: CgColors.bg, alignment: Alignment.center, child: const CgSpinner()),
      GamePhase.intro => IntroView(c: c, lang: _lang, onExit: widget.onExit, helpButton: _help(context), slotBuilder: widget.slotBuilder),
      GamePhase.result => ResultView(c: c, onExit: widget.onExit, helpButton: _help(context), slotBuilder: widget.slotBuilder),
      GamePhase.message => MessageView(c: c, onExit: widget.onExit, helpButton: _help(context)),
      _ => _stage(context),
    };
    if (widget.helpLang != null) {
      final inner = body;
      body = ValueListenableBuilder(valueListenable: widget.helpLang!, builder: (_, _, _) => inner);
    }
    final base = DefaultTextStyle.of(context).style;
    return EmojiScope(
      builder: widget.emojiBuilder ?? defaultEmoji,
      textBuilder: widget.textBuilder,
      child: DefaultTextStyle(
        style: base.copyWith(fontFamily: widget.fontFamily ?? base.fontFamily, color: CgColors.text, decoration: TextDecoration.none),
        child: Stack(children: [
          Positioned.fill(child: body),
          Positioned(
            left: 16,
            right: 16,
            bottom: 24,
            child: IgnorePointer(
              child: ValueListenableBuilder(
                valueListenable: c.toast,
                builder: (_, t, _) => AnimatedOpacity(
                  opacity: t == null ? 0 : 1,
                  duration: const Duration(milliseconds: 200),
                  child: t == null
                      ? const SizedBox.shrink()
                      : Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                            decoration: BoxDecoration(color: const Color(0xEE1C2733), borderRadius: BorderRadius.circular(12)),
                            child: Semantics(liveRegion: true, child: CgText(t, textAlign: TextAlign.center, style: const TextStyle(color: CgColors.text, fontSize: 15))),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _stage(BuildContext context) {
    final g = c.game;
    final firstDemo = c.howtoCards.where((x) => x.hasGesture).firstOrNull;
    final phase = c.phase;
    return Container(
      color: CgColors.bgDeep,
      child: SafeArea(
        child: Column(children: [
          HudBar(c: c, onQuit: _quit),
          Expanded(
            child: Stack(children: [
              Positioned.fill(
                child: LayoutBuilder(builder: (context, box) {
                  final sz = box.biggest;
                  if (c.ctx?.size != sz) {
                    if (c.ctx == null) {
                      c.setStageSize(sz);
                    } else {
                      SchedulerBinding.instance.addPostFrameCallback((_) {
                        if (mounted) c.setStageSize(sz);
                      });
                    }
                  }
                  return ClipRect(
                    child: RepaintBoundary(
                      key: _areaKey,
                      child: g == null ? const SizedBox.expand() : Builder(builder: g.build),
                    ),
                  );
                }),
              ),
              if (firstDemo != null)
                Positioned.fill(
                  child: ValueListenableBuilder(
                    valueListenable: c.demoVisible,
                    builder: (_, v, _) => AnimatedOpacity(
                      opacity: v && phase == GamePhase.playing ? 1 : 0,
                      duration: const Duration(milliseconds: 400),
                      child: v ? StartDemo(card: firstDemo, lang: _lang) : const SizedBox.shrink(),
                    ),
                  ),
                ),
              if (phase == GamePhase.countdown) CountdownOverlay(c: c),
              if (phase == GamePhase.starting)
                Positioned.fill(child: Container(color: const Color(0x660B1830), alignment: Alignment.center, child: const CgSpinner())),
            ]),
          ),
        ]).let((col) => Stack(children: [
              Positioned.fill(child: col),
              if (phase == GamePhase.paused && !_confirmQuit) _pauseOverlay(context),
              if (_confirmQuit) _confirmOverlay(),
              if (phase == GamePhase.ending)
                CgOverlay(children: [
                  emoji(context, '⭐', 56),
                  const CgText('결과를 저장하는 중…', style: titleStyle, textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  CgText(c.endingText, style: bodyStyle, textAlign: TextAlign.center),
                  const SizedBox(height: 16),
                  const CgSpinner(),
                ]),
              if (c.rotateNeeded && phase != GamePhase.ending)
                CgOverlay(children: [
                  emoji(context, '📱', 64),
                  const CgText('화면을 가로로 돌려 주세요', style: titleStyle, textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                  const CgText('이 미션은 가로 화면에서 진행해요. 화면 회전 잠금이 켜져 있다면 꺼 주세요.', style: bodyStyle, textAlign: TextAlign.center),
                ]),
            ])),
      ),
    );
  }

  Widget _pauseOverlay(BuildContext context) => CgOverlay(children: [
        emoji(context, '⏸️', 56),
        CgText(c.pauseReason, style: titleStyle, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        const CgText('준비되면 계속하기를 눌러 주세요.', style: bodyStyle, textAlign: TextAlign.center),
        const SizedBox(height: 18),
        CgButton(label: '계속하기', minWidth: 200, onTap: c.resume),
        const SizedBox(height: 10),
        CgButton(label: '그만하기', kind: BtnKind.ghost, minWidth: 200, onTap: () => setState(() => _confirmQuit = true)),
        if (_help(context) != null) Padding(padding: const EdgeInsets.only(top: 12), child: _help(context)),
      ]);

  Widget _confirmOverlay() => CgOverlay(children: [
        const CgText('게임을 그만두고 나갈까요?', style: titleStyle, textAlign: TextAlign.center),
        const SizedBox(height: 8),
        const CgText('이번 기록은 저장되지 않아요.', style: bodyStyle, textAlign: TextAlign.center),
        const SizedBox(height: 18),
        CgButton(label: '그만하기', minWidth: 200, onTap: _quitConfirmed),
        const SizedBox(height: 10),
        CgButton(label: '계속하기', kind: BtnKind.ghost, minWidth: 200, onTap: () {
          setState(() => _confirmQuit = false);
          c.resume();
        }),
      ]);
}

extension<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
