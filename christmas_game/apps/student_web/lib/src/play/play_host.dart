// ============================================================================
//  PLAY HOST SEAM — `/#/play/<id>` 의 유일한 연결 지점
// ============================================================================
//  지금은 미니게임 본체가 없다(v4.0 학생 웹 1단계). 이 파일은
//    1) `/api/play/<id>/info` 를 불러 소개 화면(이름·아이콘·단계 배지·한 단계 쉽게/어렵게·
//       그림 설명 카드 + 번역 줄·보상·시작 버튼/막힌 이유·글로 자세히 보기·도움말 언어·
//       🙋 도와주세요·공지 띠·홍보 슬롯 game_intro)을 그리고
//    2) [▶ 시작하기] 를 누르면 게임 자리에 "GameHost 자리(준비 중)" 표시를 보여 준다.
//
//  나중에 packages/game_kit 의 GameHost 를 붙일 때는 이 파일만 고친다:
//    - pubspec 에 cg_game_kit(+ 게임 레지스트리 패키지) 의존성 추가
//    - [PlayRoute.build] 에서 `_PlayIntro` 대신
//        GameHost(gameId: id, preview: preview, backend: <Api 로 만든 GameBackend>,
//                 registry: <game registry>, onExit: () => goPath(context, '/map'),
//                 onLoginRequired: () => goPath(context, loginPath('/play/$id')),
//                 onPhaseChanged: (c) => playing.set(!c.showNotices),
//                 helpButtonBuilder: (_) => const TeacherHelpBox(screen: 'intro'),
//                 slotBuilder: (ctx, slot) => PromoSlot(slot), ...)
//      를 돌려준다. 게임 조작 중에는 공지 띠·홍보·도와주세요 버튼을 넣지 않는다
//      (playingProvider 가 true 면 NoticeBanner 가 숨는다).
// ============================================================================
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../env.dart';
import '../nav.dart';
import '../state.dart';
import '../text/cg_text.dart';
import '../text/emoji.dart';
import '../ui/help.dart';
import '../ui/notice_bar.dart';
import '../ui/promo.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

class PlayRoute extends StatelessWidget {
  const PlayRoute({super.key, required this.gameId, this.preview = false, this.difficulty});
  final String gameId;
  final bool preview;
  final String? difficulty;
  @override
  Widget build(BuildContext context) => _PlayIntro(gameId: gameId, preview: preview, difficulty: difficulty);
}

class _PlayIntro extends ConsumerStatefulWidget {
  const _PlayIntro({required this.gameId, required this.preview, this.difficulty});
  final String gameId;
  final bool preview;
  final String? difficulty;
  @override
  ConsumerState<_PlayIntro> createState() => _PlayIntroState();
}

class _PlayIntroState extends ConsumerState<_PlayIntro> {
  Json? info;
  (String, String, bool)? msg; // title, body, retry
  int shift = 0;
  bool started = false;
  bool more = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    appContainer.read(playingProvider.notifier).set(false);
    super.dispose();
  }

  Future<void> _load() async {
    final id = Uri.encodeComponent(widget.gameId);
    final url = '/api/play/$id/info${widget.preview ? '?preview=1&difficulty=${Uri.encodeQueryComponent(widget.difficulty ?? '')}' : ''}';
    try {
      final d = await Api.get(url);
      if (!mounted) return;
      if (d.loginRequired) {
        goPath(context, loginPath('/play/${widget.gameId}'), replace: true);
        return;
      }
      if (!d.ok) {
        setState(() => msg = (d.s('title').isEmpty ? '미션을 열 수 없어요' : d.s('title'), d.s('error').isEmpty ? '잠시 후 다시 시도해 주세요.' : d.s('error'), false));
        return;
      }
      Env.setTitle('${d.m('game').s('name')} - 크리스마스 미션');
      setState(() => info = d);
    } catch (_) {
      if (mounted) setState(() => msg = ('연결할 수 없어요', '학원 Wi-Fi에 연결되어 있는지 확인한 뒤 새로고침해 주세요.', true));
    }
  }

  Json _opt() {
    final o = info?.mo('shift_options') ?? const {};
    final v = o['$shift'] ?? o['0'];
    return v is Map ? v.cast<String, dynamic>() : const {};
  }

  @override
  Widget build(BuildContext context) {
    if (msg != null) return _message(msg!);
    if (info == null) {
      return const PageShell(children: [SizedBox(height: 120), Center(child: CGText('불러오는 중…', style: TextStyle(color: Colors.white, fontSize: 17)))]);
    }
    if (started) return _placeholder();
    return _intro();
  }

  Widget _message((String, String, bool) m) => PageShell(children: [
        CardBox(
          child: Column(children: [
            const Align(alignment: Alignment.topRight, child: HelpQ('message', light: true)),
            const Emoji('🎄', size: 56),
            H1(m.$1, center: true),
            Muted(m.$2, center: true, domFallback: true),
            const SizedBox(height: 14),
            m.$3
                ? Btn('다시 시도', block: true, onTap: () => Env.reload())
                : Btn('미션 지도로', block: true, onTap: () => goPath(context, '/map')),
          ]),
        ),
      ]);

  Widget _intro() {
    final d = info!;
    final g = d.m('game');
    final o = _opt();
    final cards = g.l('howto_cards');
    final allowShift = d.b('allow_shift');
    final playable = d.b('playable');
    final hasMore = g.s('description').isNotEmpty || g.s('howto').isNotEmpty;
    return PageShell(children: [
      Row(children: [
        Semantics(
          container: true,
          button: true,
          label: '미션 지도로',
          excludeSemantics: true,
          onTap: () => goPath(context, '/map'),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => goPath(context, '/map'),
            child: const SizedBox(height: 48, child: Center(child: CGText('← 지도', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16)))),
          ),
        ),
        const Spacer(),
        if ((o.s('label').isNotEmpty ? o.s('label') : d.s('difficulty_label')).isNotEmpty)
          Semantics(label: 'intro-diff', child: ChipBox(o.s('label').isNotEmpty ? o.s('label') : d.s('difficulty_label'), gold: true)),
        const SizedBox(width: 6),
        const HelpQ('intro'),
      ]),
      const NoticeBanner(where: 'intro'),
      Row(children: [
        SizedBox(
          width: 64,
          height: 64,
          child: g.s('icon_url').isNotEmpty
              ? Image.network(g.s('icon_url'), errorBuilder: (_, _, _) => Emoji(g.s('icon_emoji').isEmpty ? '🎄' : g.s('icon_emoji'), size: 52))
              : Center(child: Emoji(g.s('icon_emoji').isEmpty ? '🎄' : g.s('icon_emoji'), size: 52)),
        ),
        const SizedBox(width: 10),
        Expanded(child: H1(g.s('name'), color: Colors.white)),
      ]),
      if (widget.preview) const NoticeBox('관리자 테스트 플레이 — 기록·보상에 반영되지 않습니다.'),
      if (cards.isNotEmpty) const SizedBox(height: 8),
      if (cards.isNotEmpty)
        Semantics(
          label: '게임 방법 그림 설명',
          child: LayoutBuilder(builder: (c, bc) {
            final cols = cards.length >= 3 && bc.maxWidth >= 330 ? 3 : 2;
            final w = (bc.maxWidth - (cols - 1) * 8) / cols;
            return Wrap(spacing: 8, runSpacing: 8, children: [for (final (i, card) in cards.indexed) SizedBox(width: w, child: _HowtoCard(i + 1, card))]);
          }),
        ),
      const SizedBox(height: 12),
      CardBox(
        margin: EdgeInsets.zero,
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Expanded(child: CGText(d.s('reward_text'), domFallback: true, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15))),
          if (d.s('reward_coins').isNotEmpty && d['reward_coins'] != 0) ChipBox('${d['reward_coins']}', gold: true),
        ]),
      ),
      if (allowShift) ...[
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _shiftBtn(-1, '⬇ 한 단계 쉽게')),
          const SizedBox(width: 8),
          Expanded(child: _shiftBtn(1, '⬆ 한 단계 어렵게')),
        ]),
        if (o.s('label').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Muted(o.s('label'), center: true, color: Colors.white)),
      ],
      if (!playable && d.s('block_reason').isNotEmpty) NoticeBox(d.s('block_reason'), kind: NoticeKind.no),
      const SizedBox(height: 12),
      Semantics(
        label: 'start-btn',
        child: Btn('▶ 시작하기', block: true, minHeight: 64, fontSize: 21, onTap: playable ? _start : null),
      ),
      const SizedBox(height: 12),
      const Center(child: HelpLangSelector(compact: true, dark: true)),
      if (hasMore) ...[
        const SizedBox(height: 8),
        Semantics(
          container: true,
          button: true,
          expanded: more,
          label: '글로 자세히 보기',
          excludeSemantics: true,
          onTap: () => setState(() => more = !more),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => more = !more),
            child: SizedBox(height: 48, child: Center(child: CGText('${more ? '▼' : '▶'} 글로 자세히 보기', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)))),
          ),
        ),
        if (more)
          CardBox(margin: EdgeInsets.zero, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (g.s('description').isNotEmpty) CGText(g.s('description'), domFallback: true),
            if (g.s('howto').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: CGText(g.s('howto'), domFallback: true)),
          ])),
      ],
      const TeacherHelpBox(screen: 'intro', dark: true),
      if (!widget.preview) const PromoSlot('game_intro'),
    ]);
  }

  Widget _shiftBtn(int step, String label) {
    final on = shift == step;
    final oo = info!.mo('shift_options')?['$step'];
    final pct = oo is Map ? oo['coin_pct'] : null;
    return Semantics(
      container: true,
      button: true,
      toggled: on,
      label: label,
      excludeSemantics: true,
      onTap: () => setState(() => shift = on ? 0 : step),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => shift = on ? 0 : step),
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: on ? C.gold : const Color(0x24FFFFFF),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: on ? C.gold : const Color(0x66FFFFFF), width: 2),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            CGText(label + (on ? ' ✓' : ''), textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14.5, color: on ? const Color(0xFF3A2A00) : Colors.white)),
            if (on && pct != null && pct != 100) CGText('코인 $pct%', style: const TextStyle(fontSize: 12, color: Color(0xFF3A2A00))),
          ]),
        ),
      ),
    );
  }

  void _start() {
    // 실제 게임은 GameHost 가 /api/session/start 부터 맡는다. 지금은 자리 표시만.
    appContainer.read(playingProvider.notifier).set(true);
    Env.debugMark('play_started', widget.gameId);
    setState(() => started = true);
  }

  void _stopPlaceholder() {
    appContainer.read(playingProvider.notifier).set(false);
    setState(() => started = false);
  }

  Widget _placeholder() {
    final g = info!.m('game');
    return Container(
      color: const Color(0xFF0A1A2C),
      child: SafeArea(
        child: Column(children: [
          SizedBox(
            height: 56,
            child: Row(children: [
              Semantics(
                container: true,
                button: true,
                label: '나가기',
                excludeSemantics: true,
                onTap: _stopPlaceholder,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _stopPlaceholder,
                  child: const SizedBox(width: 56, height: 56, child: Center(child: CGText('×', style: TextStyle(color: Colors.white, fontSize: 24)))),
                ),
              ),
            ]),
          ),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Semantics(
                  label: 'game-host-placeholder',
                  child: Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      border: Border.all(color: C.gold, width: 3),
                      borderRadius: BorderRadius.circular(18),
                      color: const Color(0x14FFFFFF),
                    ),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const CGText('🧩 GameHost 자리 (준비 중)', textAlign: TextAlign.center, style: TextStyle(color: C.gold, fontWeight: FontWeight.w900, fontSize: 20)),
                      const SizedBox(height: 8),
                      CGText('${g.s('name')} · ${g.s('module')}', domFallback: true, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15)),
                      const SizedBox(height: 8),
                      const CGText('이 화면은 학생 웹 1단계의 자리 표시예요. 미니게임은 packages/game_kit 의 GameHost 가 이 자리에 붙어요. 기록·코인은 저장되지 않아요.',
                          textAlign: TextAlign.center, style: TextStyle(color: Color(0xCCFFFFFF), fontSize: 14)),
                      const SizedBox(height: 14),
                      Btn('미션 지도로', kind: BtnKind.ghost, onTap: () => goPath(context, '/map')),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

class _HowtoCard extends StatelessWidget {
  const _HowtoCard(this.n, this.card);
  final int n;
  final Json card;
  @override
  Widget build(BuildContext context) {
    final bad = card.b('bad');
    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: bad ? const Color(0xFFFDECEC) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: bad ? C.red : C.line, width: 2),
      ),
      child: Column(children: [
        Align(alignment: Alignment.topLeft, child: CGText('$n', style: const TextStyle(fontWeight: FontWeight.w900, color: C.green))),
        SizedBox(
          height: 64,
          child: Stack(alignment: Alignment.center, children: [
            Emoji(card.s('icon').isEmpty ? '🎄' : card.s('icon'), size: 48),
            if (bad) const Positioned(right: 0, top: 0, child: CGText('×', style: TextStyle(color: C.red, fontSize: 26, fontWeight: FontWeight.w900))),
          ]),
        ),
        CGText(card.s('text'), domFallback: true, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        CardSub(card),
      ]),
    );
  }
}
