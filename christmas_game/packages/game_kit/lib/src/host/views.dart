// 소개·게임·결과·안내 화면 (legacy play.html 의 각 section 을 옮김).
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../controller.dart';
import '../manifest.dart';
import '../phase.dart';
import '../platform/platform.dart' as platform;
import 'howto_cards.dart';
import 'ui.dart';

/// 앱이 끼워 넣는 홍보 슬롯 (`game_intro`, `game_result`). 게임 조작 화면에는 넣지 않는다.
typedef SlotBuilder = Widget Function(BuildContext context, String slot);

class _Wrap extends StatelessWidget {
  const _Wrap({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
        color: CgColors.bg,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), child: child),
            ),
          ),
        ),
      );
}

// ======================= 소개 =======================

class IntroView extends StatefulWidget {
  const IntroView({super.key, required this.c, required this.lang, this.onExit, this.helpButton, this.slotBuilder});
  final GameSessionController c;
  final String lang;
  final VoidCallback? onExit;
  final Widget? helpButton;
  final SlotBuilder? slotBuilder;
  @override
  State<IntroView> createState() => _IntroViewState();
}

class _IntroViewState extends State<IntroView> {
  bool _more = false;
  bool _videoFailed = false;

  void _speak(List<HowtoCard> cards, String name) {
    final lang = widget.lang;
    final useSub = lang != 'ko' && cards.every((c) => c.sub(lang) != null);
    final parts = <String>[name];
    for (final (i, c) in cards.indexed) {
      parts.add(useSub ? '${i + 1}. ${c.sub(lang)}' : '${i + 1}번. ${c.bad ? '조심! ' : ''}${c.text}');
    }
    platform.speak(parts.join('. '), lang: useSub ? (lang == 'zh' ? 'zh-CN' : 'ru-RU') : 'ko-KR');
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final g = c.gameInfo;
    final cards = c.howtoCards;
    final name = (g['name'] ?? '').toString();
    final opt = c.chosenOption;
    final diffLabel = (opt['label'] ?? c.info?['difficulty_label'] ?? '').toString();
    final iconUrl = g['icon_url'] as String?;
    final video = g['howto_video'] as String?;
    final desc = (g['description'] ?? '').toString();
    final howto = (g['howto'] ?? '').toString();
    final starting = c.phase == GamePhase.starting;
    return _Wrap(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          if (widget.onExit != null)
            Semantics(
              button: true,
              label: '미션 지도로',
              child: GestureDetector(
                onTap: widget.onExit,
                behavior: HitTestBehavior.opaque,
                child: const SizedBox(
                    height: 48,
                    child: Center(child: Text('← 지도', style: TextStyle(color: CgColors.muted, fontSize: 16, fontWeight: FontWeight.w700)))),
              ),
            ),
          const Spacer(),
          if (platform.speechSupported() && cards.isNotEmpty)
            CgButton(label: '🔊 설명 듣기', kind: BtnKind.ghost, minHeight: 40, fontSize: 14, onTap: () => _speak(cards, name)),
          const SizedBox(width: 8),
          if (diffLabel.isNotEmpty) CgChip(diffLabel),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          SizedBox(
            width: 64,
            height: 64,
            child: iconUrl != null
                ? Image.network(iconUrl, errorBuilder: (ctx, _, _) => emoji(ctx, (g['icon_emoji'] ?? '🎄').toString(), 48))
                : emoji(context, (g['icon_emoji'] ?? '🎄').toString(), 48),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(name, style: titleStyle)),
        ]),
        if (c.preview) const CgNotice('관리자 테스트 플레이 — 기록·보상에 반영되지 않습니다.'),
        if (video != null && !_videoFailed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: platform.videoView(video, onError: () => setState(() => _videoFailed = true)) ?? const SizedBox.shrink(),
            ),
          ),
        const SizedBox(height: 10),
        HowtoCards(cards: cards, lang: widget.lang),
        const SizedBox(height: 12),
        Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
          Text((c.info?['reward_text'] ?? '').toString(), style: const TextStyle(color: CgColors.text, fontSize: 15, fontWeight: FontWeight.w700)),
          if ((c.info?['reward_coins'] ?? '').toString().isNotEmpty) CgChip((c.info!['reward_coins']).toString()),
        ]),
        if (c.info?['allow_shift'] == true) ...[
          const SizedBox(height: 10),
          _LevelShift(c: c),
        ],
        if (!c.playable && (c.info?['block_reason'] ?? '').toString().isNotEmpty)
          CgNotice((c.info!['block_reason']).toString(), kind: 'no'),
        const SizedBox(height: 12),
        CgButton(
          label: starting ? '준비 중...' : '▶ 시작하기',
          block: true,
          minHeight: 60,
          fontSize: 20,
          onTap: c.playable && !starting ? c.startGame : null,
        ),
        if (widget.helpButton != null) Padding(padding: const EdgeInsets.only(top: 10), child: widget.helpButton),
        if (desc.isNotEmpty || howto.isNotEmpty) ...[
          const SizedBox(height: 12),
          Semantics(
            button: true,
            label: '글로 자세히 보기',
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _more = !_more),
              child: SizedBox(
                height: 44,
                child: Row(children: [
                  Text(_more ? '▾ 글로 자세히 보기' : '▸ 글로 자세히 보기', style: const TextStyle(color: CgColors.muted, fontSize: 14)),
                ]),
              ),
            ),
          ),
          if (_more) ...[
            if (desc.isNotEmpty) Text(desc, style: bodyStyle),
            if (howto.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(howto, style: bodyStyle)),
          ],
        ],
        if (!c.preview && widget.slotBuilder != null) widget.slotBuilder!(context, 'game_intro'),
      ]),
    );
  }
}

class _LevelShift extends StatelessWidget {
  const _LevelShift({required this.c});
  final GameSessionController c;
  @override
  Widget build(BuildContext context) {
    Widget btn(int step, String label) {
      final on = c.shift == step;
      final o = (c.shiftOptions['$step'] as Map?) ?? const {};
      final pct = o['coin_pct'];
      return Expanded(
        child: CgButton(
          label: label + (on ? ' ✓' : ''),
          kind: BtnKind.ghost,
          selected: on,
          minHeight: 48,
          fontSize: 14,
          small: on && pct is num && pct != 100 ? '코인 $pct%' : null,
          onTap: () => c.toggleShift(step),
        ),
      );
    }

    return Column(children: [
      Text((c.chosenOption['label'] ?? '').toString(), style: const TextStyle(color: CgColors.gold, fontSize: 14, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Row(children: [btn(-1, '⬇ 한 단계 쉽게'), const SizedBox(width: 8), btn(1, '⬆ 한 단계 어렵게')]),
    ]);
  }
}

// ======================= 게임 =======================

/// 시작 직후 손가락 시범 (반투명, 터치는 게임으로 그대로 전달).
class StartDemo extends StatelessWidget {
  const StartDemo({super.key, required this.card, required this.lang});
  final HowtoCard card;
  final String lang;
  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: const Color(0xAA0B1830), borderRadius: BorderRadius.circular(20)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CardPicture(card: card, size: 140),
              const SizedBox(height: 8),
              Text(card.text, style: const TextStyle(color: CgColors.text, fontSize: 20, fontWeight: FontWeight.w800)),
              if (card.sub(lang) != null) SizedBox(width: 220, child: platform.domText(card.sub(lang)!, lang: lang, fontSize: 14)),
            ]),
          ),
        ),
      );
}

class HudBar extends StatelessWidget {
  const HudBar({super.key, required this.c, required this.onQuit});
  final GameSessionController c;
  final VoidCallback onQuit;
  @override
  Widget build(BuildContext context) => Container(
        height: 52,
        color: CgColors.bgDeep,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(children: [
          Semantics(
            button: true,
            label: '나가기',
            child: GestureDetector(
              onTap: onQuit,
              behavior: HitTestBehavior.opaque,
              child: const SizedBox(width: 48, height: 48, child: Center(child: Text('✕', style: TextStyle(color: CgColors.text, fontSize: 22)))),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: c.hud,
              builder: (context, h, _) => Row(children: [
                if (h.scoreLabel != null) ...[CgChip(h.scoreLabel!), const SizedBox(width: 6)],
                if (h.timeLabel != null) ...[CgChip(h.timeLabel!), const SizedBox(width: 6)],
                if (h.text != null && h.text!.isNotEmpty) Flexible(child: CgChip(h.text!)),
              ]),
            ),
          ),
        ]),
      );
}

class CountdownOverlay extends StatelessWidget {
  const CountdownOverlay({super.key, required this.c});
  final GameSessionController c;
  @override
  Widget build(BuildContext context) => Positioned.fill(
        child: IgnorePointer(
          child: Container(
            color: const Color(0x660B1830),
            alignment: Alignment.center,
            child: ValueListenableBuilder(
              valueListenable: c.countdown,
              builder: (context, v, _) {
                final n = v.ceil();
                final frac = v - v.floor();
                return Semantics(
                  liveRegion: true,
                  label: '$n',
                  child: Transform.scale(
                    scale: 0.8 + 0.4 * (frac == 0 ? 1 : frac),
                    child: Text(n > 0 ? '$n' : '시작!',
                        style: const TextStyle(color: CgColors.gold, fontSize: 96, fontWeight: FontWeight.w900, height: 1)),
                  ),
                );
              },
            ),
          ),
        ),
      );
}

// ======================= 결과 =======================

class ResultView extends StatelessWidget {
  const ResultView({super.key, required this.c, required this.onExit, this.helpButton, this.slotBuilder});
  final GameSessionController c;
  final VoidCallback? onExit;
  final Widget? helpButton;
  final SlotBuilder? slotBuilder;

  @override
  Widget build(BuildContext context) {
    final d = c.response ?? const {};
    final r = (d['result'] as Map?) ?? const {};
    final stars = (r['stars'] as num?)?.toInt() ?? 0;
    final me = d['me'] as Map?;
    final prog = d['progress'] as Map?;
    final rankUp = d['rank_up'] as Map?;
    final next = (d['next_hint'] ?? '').toString();
    const dark = TextStyle(color: CgColors.textDark, fontSize: 15);
    Widget stat(String v, String label) => Expanded(
          child: Column(children: [
            Text(v, style: const TextStyle(color: CgColors.textDark, fontSize: 22, fontWeight: FontWeight.w800)),
            Text(label, style: const TextStyle(color: CgColors.mutedDark, fontSize: 12)),
          ]),
        );
    return _Wrap(
      child: Column(children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: CgColors.cardLight, borderRadius: BorderRadius.circular(18)),
          child: Column(children: [
            Text(stars > 0 ? '미션 성공!' : '아쉬워요! 다시 도전해 볼까요?',
                textAlign: TextAlign.center,
                style: const TextStyle(color: CgColors.textDark, fontSize: 24, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            _Stars(stars: stars),
            Text((r['score_text'] ?? '점수 ${r['score'] ?? 0}').toString(),
                style: const TextStyle(color: CgColors.textDark, fontSize: 20, fontWeight: FontWeight.w800)),
            if (d['preview'] == true) const CgNotice('테스트 플레이 결과는 기록·보상에 반영되지 않았습니다.'),
            const SizedBox(height: 10),
            Row(children: [
              stat(((r['coins'] as num?) ?? 0) > 0 ? '+${r['coins']}' : '0', '획득 코인'),
              stat(me != null ? '${me['coins_available']}' : '-', '사용 가능 코인'),
              stat(prog != null ? '${prog['completed']} / ${prog['total']}' : '-', '완료 미션'),
            ]),
            if ((r['coin_note'] ?? '').toString().isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text(r['coin_note'].toString(), style: const TextStyle(color: CgColors.mutedDark, fontSize: 13))),
            const SizedBox(height: 8),
            Text.rich(TextSpan(style: dark, children: [
              const TextSpan(text: '남은 미션 '),
              TextSpan(text: prog != null ? '${prog['remaining']}' : '-', style: const TextStyle(fontWeight: FontWeight.w800)),
              const TextSpan(text: '개'),
            ])),
            if (rankUp != null)
              CgNotice('🏆 ${rankUp['group']} 순위가 ${rankUp['up']}계단 올랐어요! (${rankUp['before']}위 → ${rankUp['after']}위)'),
            if (next.isNotEmpty) CgNotice('🧭 $next', kind: 'ok'),
            if (d['all_complete'] == true) const CgNotice('🎉 모든 미션을 완료했어요!', kind: 'ok'),
            if (d['event_ended'] == true && (d['event_msg'] ?? '').toString().isNotEmpty) CgNotice(d['event_msg'].toString()),
            const SizedBox(height: 12),
            Row(children: [
              if (onExit != null) ...[Expanded(child: CgButton(label: '미션 지도로', onTap: onExit)), const SizedBox(width: 8)],
              Expanded(child: CgButton(label: '다시 도전', kind: BtnKind.ghostDark, onTap: c.retry)),
            ]),
            if (helpButton != null) Padding(padding: const EdgeInsets.only(top: 10), child: helpButton),
          ]),
        ),
        if (!c.preview && slotBuilder != null) slotBuilder!(context, 'game_result'),
      ]),
    );
  }
}

class _Stars extends StatefulWidget {
  const _Stars({required this.stars});
  final int stars;
  @override
  State<_Stars> createState() => _StarsState();
}

class _StarsState extends State<_Stars> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1000))..forward();
  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: '별 ${widget.stars}개',
        child: AnimatedBuilder(
          animation: _a,
          builder: (context, _) => Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < 3; i++)
              Builder(builder: (_) {
                final start = 0.15 + i * 0.2;
                final t = ((_a.value - start) / 0.35).clamp(0.0, 1.0);
                final on = i < widget.stars;
                final s = on ? (t < 0.6 ? t / 0.6 * 1.25 : 1.25 - (t - 0.6) / 0.4 * 0.25) : 1.0;
                return Transform.scale(
                  scale: math.max(0.01, on ? s : 1),
                  child: Text('★', style: TextStyle(fontSize: 52, color: on ? CgColors.gold : const Color(0xFFD5DCE4), height: 1.1)),
                );
              }),
          ]),
        ),
      );
}

// ======================= 안내 =======================

class MessageView extends StatelessWidget {
  const MessageView({super.key, required this.c, this.onExit, this.helpButton});
  final GameSessionController c;
  final VoidCallback? onExit;
  final Widget? helpButton;
  @override
  Widget build(BuildContext context) {
    final m = c.message ?? const GameMessage('', '', []);
    return _Wrap(
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: CgColors.cardLight, borderRadius: BorderRadius.circular(18)),
        child: Column(children: [
          emoji(context, '🎄', 56),
          Text(m.title, textAlign: TextAlign.center, style: const TextStyle(color: CgColors.textDark, fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(m.body, textAlign: TextAlign.center, style: const TextStyle(color: CgColors.mutedDark, fontSize: 15, height: 1.4)),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
            for (final a in m.actions)
              switch (a) {
                MessageAction.retry => CgButton(label: '다시 시도', onTap: c.retry),
                MessageAction.exit => CgButton(label: '미션 지도로', kind: m.actions.length > 1 ? BtnKind.ghostDark : BtnKind.primary, onTap: onExit),
              },
          ]),
          if (helpButton != null) Padding(padding: const EdgeInsets.only(top: 10), child: helpButton),
        ]),
      ),
    );
  }
}
