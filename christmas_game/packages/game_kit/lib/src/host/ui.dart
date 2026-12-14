// 프레임워크 화면의 작은 공통 부품 (Material 없이 widgets 만 사용 → 게임 화면이 가볍다).
import 'package:flutter/widgets.dart';

/// 색 (legacy app.css 의 밤하늘·크리스마스 색).
abstract final class CgColors {
  static const bg = Color(0xFF0F2A45);
  static const bgDeep = Color(0xFF0B1830);
  static const card = Color(0xFF173A5E);
  static const cardLight = Color(0xFFFFFFFF);
  static const text = Color(0xFFFFFFFF);
  static const textDark = Color(0xFF1C2733);
  static const muted = Color(0xFFB7C6D9);
  static const mutedDark = Color(0xFF5D6B7A);
  static const primary = Color(0xFFD7263D); // 빨강
  static const green = Color(0xFF1F8A4C);
  static const gold = Color(0xFFFFC83D);
  static const chip = Color(0x33FFFFFF);
  static const overlay = Color(0xE60B1830);
  static const noticeBg = Color(0xFFFFF4CC);
  static const noticeOk = Color(0xFFE3F6EA);
  static const noticeNo = Color(0xFFFDE3E3);
}

/// 이모지 그리기. 앱이 이모지 이미지(assets)로 바꿔 끼울 수 있다 ([GameHost.emojiBuilder]).
typedef EmojiBuilder = Widget Function(String emoji, double size);

Widget defaultEmoji(String emoji, double size) =>
    Text(emoji, style: TextStyle(fontSize: size * 0.86, height: 1.15), textAlign: TextAlign.center);

/// 글자 그리기. 앱이 자기 글자 위젯(이모지 그림 섞어 쓰기 등)으로 바꿔 끼울 수 있다 ([GameHost.textBuilder]).
typedef TextBuilder = Widget Function(String text, TextStyle? style, TextAlign? textAlign, int? maxLines, TextOverflow? overflow);

class EmojiScope extends InheritedWidget {
  const EmojiScope({super.key, required this.builder, this.textBuilder, required super.child});
  final EmojiBuilder builder;
  final TextBuilder? textBuilder;
  static EmojiScope? _of(BuildContext c) => c.dependOnInheritedWidgetOfExactType<EmojiScope>();
  static EmojiBuilder of(BuildContext c) => _of(c)?.builder ?? defaultEmoji;
  @override
  bool updateShouldNotify(EmojiScope old) => old.builder != builder || old.textBuilder != textBuilder;
}

/// 프레임워크 화면의 모든 글자 (앱의 [TextBuilder] 가 있으면 그것으로).
class CgText extends StatelessWidget {
  const CgText(this.data, {super.key, this.style, this.textAlign, this.maxLines, this.overflow});
  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  @override
  Widget build(BuildContext context) {
    final tb = EmojiScope._of(context)?.textBuilder;
    if (tb != null) return tb(data, style, textAlign, maxLines, overflow);
    return Text(data, style: style, textAlign: textAlign, maxLines: maxLines, overflow: overflow);
  }
}

Widget emoji(BuildContext context, String e, double size) => SizedBox(
      width: size * 1.2,
      height: size * 1.2,
      child: Center(child: EmojiScope.of(context)(e, size)),
    );

enum BtnKind { primary, green, ghost, ghostDark, light }

/// 48px 이상 터치 버튼. 접근성(스크린 리더·자동 테스트)을 위해 Semantics(button) 를 단다.
class CgButton extends StatefulWidget {
  const CgButton({
    super.key,
    required this.label,
    required this.onTap,
    this.kind = BtnKind.primary,
    this.block = false,
    this.minHeight = 52,
    this.minWidth = 0,
    this.small,
    this.selected = false,
    this.fontSize = 17,
  });

  final String label;
  final VoidCallback? onTap;
  final BtnKind kind;
  final bool block;
  final double minHeight;
  final double minWidth;
  final String? small;
  final bool selected;
  final double fontSize;

  @override
  State<CgButton> createState() => _CgButtonState();
}

class _CgButtonState extends State<CgButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final (bg, fg, border) = switch (widget.kind) {
      BtnKind.primary => (CgColors.primary, CgColors.text, null),
      BtnKind.green => (CgColors.green, CgColors.text, null),
      BtnKind.ghost => (widget.selected ? CgColors.gold : const Color(0x00000000), widget.selected ? CgColors.textDark : CgColors.text,
          CgColors.muted),
      BtnKind.ghostDark => (const Color(0x00000000), CgColors.textDark, CgColors.mutedDark),
      BtnKind.light => (CgColors.cardLight, CgColors.textDark, null),
    };
    final child = Container(
      constraints: BoxConstraints(minHeight: widget.minHeight, minWidth: widget.minWidth),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
      decoration: BoxDecoration(
        color: enabled ? bg : bg.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(14),
        border: border == null ? null : Border.all(color: border, width: 1.5),
      ),
      alignment: Alignment.center,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        CgText(widget.label,
            textAlign: TextAlign.center,
            style: TextStyle(color: enabled ? fg : fg.withValues(alpha: 0.7), fontSize: widget.fontSize, fontWeight: FontWeight.w700)),
        if (widget.small != null)
          CgText(widget.small!, style: TextStyle(color: fg.withValues(alpha: 0.85), fontSize: 12, fontWeight: FontWeight.w600)),
      ]),
    );
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 0.96 : 1,
          duration: const Duration(milliseconds: 80),
          child: widget.block ? SizedBox(width: double.infinity, child: child) : child,
        ),
      ),
    );
  }
}

/// 공지 상자 (legacy .notice / .notice.ok / .notice.no).
class CgNotice extends StatelessWidget {
  const CgNotice(this.text, {super.key, this.kind = 'info'});
  final String text;
  final String kind;
  @override
  Widget build(BuildContext context) {
    final bg = switch (kind) { 'ok' => CgColors.noticeOk, 'no' => CgColors.noticeNo, _ => CgColors.noticeBg };
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
      child: CgText(text, style: const TextStyle(color: CgColors.textDark, fontSize: 14, height: 1.35)),
    );
  }
}

class CgChip extends StatelessWidget {
  const CgChip(this.text, {super.key, this.compact = false});
  final String text;

  /// HUD 처럼 좁은 줄에서: 좌우 여백을 줄인다.
  final bool compact;
  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10, vertical: 5),
        decoration: BoxDecoration(color: CgColors.chip, borderRadius: BorderRadius.circular(20)),
        child: CgText(text, maxLines: 1, overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: CgColors.text, fontSize: 15, fontWeight: FontWeight.w700)),
      );
}

/// 화면 전체를 덮는 반투명 안내 (일시정지·저장 중·회전).
class CgOverlay extends StatelessWidget {
  const CgOverlay({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Positioned.fill(
        child: Container(
          color: CgColors.overlay,
          padding: const EdgeInsets.all(24),
          child: Center(
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: children),
            ),
          ),
        ),
      );
}

/// 간단한 회전 로딩 표시 (Material 없이).
class CgSpinner extends StatefulWidget {
  const CgSpinner({super.key, this.size = 36});
  final double size;
  @override
  State<CgSpinner> createState() => _CgSpinnerState();
}

class _CgSpinnerState extends State<CgSpinner> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
        turns: _c,
        child: CustomPaint(size: Size.square(widget.size), painter: _SpinnerPainter()),
      );
}

class _SpinnerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..color = CgColors.gold.withValues(alpha: 0.25);
    canvas.drawArc(r.deflate(2), 0, 6.2832, false, p);
    canvas.drawArc(r.deflate(2), -1.5708, 1.5708, false, p..color = CgColors.gold);
  }

  @override
  bool shouldRepaint(_SpinnerPainter old) => false;
}

const titleStyle = TextStyle(color: CgColors.text, fontSize: 24, fontWeight: FontWeight.w800, height: 1.25);
const bodyStyle = TextStyle(color: CgColors.muted, fontSize: 15, height: 1.4);
