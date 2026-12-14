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
  const _Wrap({required this.child, this.bottom});
  final Widget child;

  /// 스크롤 밖 아래에 고정되는 띠 (소개 화면의 [▶ 시작하기]). 320×568 에서도 스크롤 없이 보인다.
  final Widget? bottom;
  @override
  Widget build(BuildContext context) {
    final scroll = SingleChildScrollView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), child: child);
    return Container(
      color: CgColors.bg,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: bottom == null
                ? scroll
                : Column(children: [
                    Expanded(child: scroll),
                    Container(
                      decoration: const BoxDecoration(
                        color: CgColors.bg,
                        border: Border(top: BorderSide(color: Color(0x33FFFFFF))),
                        boxShadow: [BoxShadow(color: Color(0x55000000), blurRadius: 10, offset: Offset(0, -2))],
                      ),
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                      child: bottom,
                    ),
                  ]),
          ),
        ),
      ),
    );
  }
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
      // [▶ 시작하기] 는 스크롤 밖 아래 띠에 고정 — 그림 카드 글이 여러 줄로 접혀도 320×568 에서 스크롤 없이 보인다.
      bottom: CgButton(
        label: starting ? '준비 중...' : '▶ 시작하기',
        block: true,
        minHeight: 60,
        fontSize: 20,
        onTap: c.playable && !starting ? c.startGame : null,
      ),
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
                    child: Center(child: CgText('← 지도', style: TextStyle(color: CgColors.muted, fontSize: 16, fontWeight: FontWeight.w700)))),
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
          Expanded(child: CgText(name, style: titleStyle)),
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
          CgText((c.info?['reward_text'] ?? '').toString(), style: const TextStyle(color: CgColors.text, fontSize: 15, fontWeight: FontWeight.w700)),
          if ((c.info?['reward_coins'] ?? '').toString().isNotEmpty) CgChip((c.info!['reward_coins']).toString()),
        ]),
        if (c.info?['allow_shift'] == true) ...[
          const SizedBox(height: 10),
          _LevelShift(c: c),
        ],
        if (!c.playable && (c.info?['block_reason'] ?? '').toString().isNotEmpty)
          CgNotice((c.info!['block_reason']).toString(), kind: 'no'),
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
                  CgText(_more ? '▾ 글로 자세히 보기' : '▸ 글로 자세히 보기', style: const TextStyle(color: CgColors.muted, fontSize: 14)),
                ]),
              ),
            ),
          ),
          if (_more) ...[
            if (desc.isNotEmpty) CgText(desc, style: bodyStyle),
            if (howto.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: CgText(howto, style: bodyStyle)),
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
      CgText((c.chosenOption['label'] ?? '').toString(), style: const TextStyle(color: CgColors.gold, fontSize: 14, fontWeight: FontWeight.w700)),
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
              CgText(card.text, style: const TextStyle(color: CgColors.text, fontSize: 20, fontWeight: FontWeight.w800)),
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
              child: const SizedBox(width: 48, height: 48, child: Center(child: CgText('✕', style: TextStyle(color: CgColors.text, fontSize: 22)))),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: c.hud,
              builder: (context, h, _) => Row(children: [
                if (h.scoreLabel != null) ...[CgChip(h.scoreLabel!, compact: true), const SizedBox(width: 4)],
                if (h.timeLabel != null) ...[CgChip(h.timeLabel!, compact: true), const SizedBox(width: 4)],
                // 게임 글자(예: '🎁 1/2  🔑 0/1')는 좁은 화면(320px)에서 자르지 않고 작은 글씨·두 줄까지 (HUD 높이는 그대로)
                if (h.text != null && h.text!.isNotEmpty) Flexible(child: HudTextChip(h.text!)),
              ]),
            ),
          ),
        ]),
      );
}

/// HUD 의 게임 글자 칩: 한 줄에 들어가면 15px, 아니면 글씨를 줄이고(최소 12px) 두 줄까지 쓴다.
/// HUD 높이(52px)는 바뀌지 않으므로 게임 영역 크기도 바뀌지 않는다.
class HudTextChip extends StatelessWidget {
  const HudTextChip(this.text, {super.key});
  final String text;

  static const _pad = 16.0; // 좌우 안쪽 여백 합

  /// [maxWidth] 안에 잘리지 않고 들어가는 (글씨 크기, 줄 수). 테스트용으로 공개.
  /// 15px 한 줄 → 13px 한 줄 → 13~10px 두 줄 순서로 찾고, 그래도 안 되면 10px 두 줄(끝 말줄임).
  static (double, int) fit(String text, double maxWidth, {TextStyle base = const TextStyle(fontWeight: FontWeight.w700)}) {
    final w = maxWidth - _pad;
    if (w <= 0) return (10, 2);
    bool fits(double fs, int lines) {
      final tp = TextPainter(
          text: TextSpan(text: text, style: base.copyWith(fontSize: fs, height: lines > 1 ? 1.15 : null)),
          textDirection: TextDirection.ltr,
          maxLines: lines)
        ..layout(maxWidth: w);
      final ok = !tp.didExceedMaxLines && tp.width <= w + 0.01;
      tp.dispose();
      return ok;
    }

    for (final (fs, lines) in const [(15.0, 1), (13.0, 1), (13.0, 2), (12.0, 2), (11.0, 2), (10.0, 2)]) {
      if (fits(fs, lines)) return (fs, lines);
    }
    return (10, 2);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final (fs, lines) = box.maxWidth.isFinite ? fit(text, box.maxWidth) : (15.0, 1);
        return Container(
          padding: EdgeInsets.symmetric(horizontal: _pad / 2, vertical: lines > 1 ? 3 : 5),
          decoration: BoxDecoration(color: CgColors.chip, borderRadius: BorderRadius.circular(lines > 1 ? 12 : 20)),
          child: CgText(text,
              maxLines: lines,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: CgColors.text, fontSize: fs, height: lines > 1 ? 1.15 : null, fontWeight: FontWeight.w700)),
        );
      });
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
                    child: CgText(n > 0 ? '$n' : '시작!',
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
            CgText(v, style: const TextStyle(color: CgColors.textDark, fontSize: 22, fontWeight: FontWeight.w800)),
            CgText(label, style: const TextStyle(color: CgColors.mutedDark, fontSize: 12)),
          ]),
        );
    return _Wrap(
      child: Column(children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: CgColors.cardLight, borderRadius: BorderRadius.circular(18)),
          child: Column(children: [
            CgText(stars > 0 ? '미션 성공!' : '아쉬워요! 다시 도전해 볼까요?',
                textAlign: TextAlign.center,
                style: const TextStyle(color: CgColors.textDark, fontSize: 24, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            _Stars(stars: stars),
            CgText((r['score_text'] ?? '점수 ${r['score'] ?? 0}').toString(),
                style: const TextStyle(color: CgColors.textDark, fontSize: 20, fontWeight: FontWeight.w800)),
            if (d['preview'] == true) const CgNotice('테스트 플레이 결과는 기록·보상에 반영되지 않았습니다.'),
            const SizedBox(height: 10),
            Row(children: [
              stat(((r['coins'] as num?) ?? 0) > 0 ? '+${r['coins']}' : '0', '획득 코인'),
              stat(me != null ? '${me['coins_available']}' : '-', '사용 가능 코인'),
              stat(prog != null ? '${prog['completed']} / ${prog['total']}' : '-', '완료 미션'),
            ]),
            if ((r['coin_note'] ?? '').toString().isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 8), child: CgText(r['coin_note'].toString(), style: const TextStyle(color: CgColors.mutedDark, fontSize: 13))),
            const SizedBox(height: 8),
            CgText('남은 미션 ${prog != null ? prog['remaining'] : '-'}개', style: dark),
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
                  child: CgText('★', style: TextStyle(fontSize: 52, color: on ? CgColors.gold : const Color(0xFFD5DCE4), height: 1.1)),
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
          CgText(m.title, textAlign: TextAlign.center, style: const TextStyle(color: CgColors.textDark, fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          CgText(m.body, textAlign: TextAlign.center, style: const TextStyle(color: CgColors.mutedDark, fontSize: 15, height: 1.4)),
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
