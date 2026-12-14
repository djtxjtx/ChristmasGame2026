// 소개 화면 그림 설명 카드 + 손가락 시범 애니메이션 (영상 없이, legacy CSS 애니메이션을 옮김).
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../manifest.dart';
import '../platform/platform.dart' as platform;
import 'ui.dart';

/// 카드 그림 칸 안에서 반복되는 손가락(👆) 시범.
class GestureDemo extends StatefulWidget {
  const GestureDemo({super.key, required this.gesture, this.size = 84});
  final String gesture;
  final double size;
  @override
  State<GestureDemo> createState() => _GestureDemoState();
}

class _GestureDemoState extends State<GestureDemo> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// 0..1 진행도 → (손가락 이동 x,y (칸 크기 비율), 누름 정도 0..1)
  (double, double, double) _pose(double t) {
    final s = widget.size;
    double ease(double x) => x < 0.5 ? 2 * x * x : 1 - math.pow(-2 * x + 2, 2) / 2;
    final g = widget.gesture;
    if (g == 'tap' || g == 'type') {
      final press = t < 0.3 ? t / 0.3 : (t < 0.45 ? 1 - (t - 0.3) / 0.15 : 0.0);
      return (0, 0.06 * s * (1 - press), press);
    }
    final m = t < 0.15 ? 0.0 : (t > 0.75 ? 1.0 : ease((t - 0.15) / 0.6));
    final d = 0.28 * s;
    return switch (g) {
      'swipe-up' => (0, d - 2 * d * m, 1),
      'swipe-down' => (0, -d + 2 * d * m, 1),
      'swipe-left' => (d - 2 * d * m, 0, 1),
      'swipe-right' || 'swipe' => (-d + 2 * d * m, 0, 1),
      'drag-x' => (-d + 2 * d * (t < 0.5 ? ease(t * 2) : 1 - ease((t - 0.5) * 2)), 0, 1),
      'drag' => (-d + 2 * d * m, d * 0.6 - 1.2 * d * m, 1),
      _ => (0, 0, 0),
    };
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final (x, y, press) = _pose(_c.value);
          final g = widget.gesture;
          return SizedBox(
            width: s,
            height: s,
            child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
              if (g == 'tap')
                Opacity(
                  opacity: (press * 0.8).clamp(0, 1),
                  child: Container(
                    width: s * 0.3 + s * 0.25 * press,
                    height: s * 0.3 + s * 0.25 * press,
                    decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: CgColors.gold, width: 3)),
                  ),
                ),
              if (g.startsWith('swipe') || g == 'drag-x' || g == 'drag')
                Transform.translate(
                  offset: Offset(x * 0.5, y * 0.5),
                  child: Container(
                    width: g.contains('up') || g.contains('down') ? 8 : s * 0.5,
                    height: g.contains('up') || g.contains('down') ? s * 0.5 : 8,
                    decoration: BoxDecoration(color: CgColors.gold.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(4)),
                  ),
                ),
              if (g == 'drag') Transform.translate(offset: Offset(x, y - s * 0.12), child: const CgText('●', style: TextStyle(color: CgColors.gold, fontSize: 18))),
              if (g == 'type') Positioned(bottom: 0, child: emoji(context, '⌨️', s * 0.3)),
              Transform.translate(
                offset: Offset(x + s * 0.1, y + s * 0.18),
                child: Transform.scale(scale: 1 - press * 0.12, child: emoji(context, '👆', s * 0.38)),
              ),
            ]),
          );
        },
      ),
    );
  }
}

/// 카드 그림 칸 (아이콘 + 손가락 시범 + ✕ 표시).
class CardPicture extends StatelessWidget {
  const CardPicture({super.key, required this.card, this.size = 84});
  final HowtoCard card;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: const Color(0x22FFFFFF), borderRadius: BorderRadius.circular(16)),
        child: Stack(alignment: Alignment.center, children: [
          emoji(context, card.icon, size * 0.42),
          if (card.hasGesture) GestureDemo(gesture: card.gesture!, size: size),
          if (card.bad)
            CgText('✕', style: TextStyle(color: CgColors.primary, fontSize: size * 0.7, fontWeight: FontWeight.w900, height: 1)),
        ]),
      );
}

/// 그림 설명 카드 목록 (2~4장). [lang] 이 ru·zh 이고 번역이 있으면 작은 번역 줄을 DOM 텍스트로 붙인다.
class HowtoCards extends StatelessWidget {
  const HowtoCards({super.key, required this.cards, required this.lang});
  final List<HowtoCard> cards;
  final String lang;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '게임 방법 그림 설명',
      child: LayoutBuilder(builder: (context, c) {
        final n = cards.length.clamp(1, 4);
        final cols = n == 4 && c.maxWidth < 360 ? 2 : n;
        final w = (c.maxWidth - (cols - 1) * 8) / cols;
        final pic = math.min(84.0, w - 12);
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (i, card) in cards.indexed)
              Container(
                width: w,
                padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
                decoration: BoxDecoration(
                  color: card.bad ? const Color(0x33D7263D) : CgColors.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: card.bad ? CgColors.primary : const Color(0x33FFFFFF)),
                ),
                child: Column(children: [
                  Align(
                    alignment: Alignment.topLeft,
                    child: Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: const BoxDecoration(color: CgColors.gold, shape: BoxShape.circle),
                      child: CgText('${i + 1}', style: const TextStyle(color: CgColors.textDark, fontWeight: FontWeight.w800, fontSize: 13)),
                    ),
                  ),
                  CardPicture(card: card, size: pic),
                  const SizedBox(height: 6),
                  CgText(card.text,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: CgColors.text, fontSize: 15, fontWeight: FontWeight.w700, height: 1.25)),
                  if (card.sub(lang) != null) platform.domText(card.sub(lang)!, lang: lang, fontSize: 12),
                ]),
              ),
          ],
        );
      }),
    );
  }
}
