// 공통 화면 부품: 버튼(터치 48px 이상), 카드, 칩, 알림 상자, 페이지 틀(안전 영역·최대 너비 480px), 토스트, 확인 창.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../text/cg_text.dart';
import 'theme.dart';

enum BtnKind { primary, green, ghost, gold }

class Btn extends StatelessWidget {
  const Btn(this.label, {super.key, this.onTap, this.kind = BtnKind.primary, this.block = false, this.minHeight = 52, this.fontSize = 17, this.child});
  final String label;
  final VoidCallback? onTap;
  final BtnKind kind;
  final bool block;
  final double minHeight;
  final double fontSize;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, shadow) = switch (kind) {
      BtnKind.primary => (C.red, Colors.white, C.redD),
      BtnKind.green => (C.green, Colors.white, C.greenD),
      BtnKind.ghost => (C.ghost, C.ink, null),
      BtnKind.gold => (C.gold, const Color(0xFF3A2A00), null),
    };
    final enabled = onTap != null;
    final content = child ??
        CGText(label,
            textAlign: TextAlign.center,
            style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: fontSize, height: 1.2));
    Widget b = Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Opacity(
          opacity: enabled ? 1 : .45,
          child: Container(
            constraints: BoxConstraints(minHeight: minHeight < 48 ? 48 : minHeight, minWidth: 48),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(14),
              boxShadow: shadow == null ? null : [BoxShadow(color: shadow, offset: const Offset(0, 4))],
            ),
            child: content,
          ),
        ),
      ),
    );
    if (block) b = SizedBox(width: double.infinity, child: b);
    return b;
  }
}

class CardBox extends StatelessWidget {
  const CardBox({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.color = Colors.white, this.margin = const EdgeInsets.symmetric(vertical: 12), this.border});
  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets margin;
  final Color color;
  final Border? border;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: margin,
        padding: padding,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(18),
          border: border,
          boxShadow: const [BoxShadow(color: Color(0x2E000000), blurRadius: 20, offset: Offset(0, 6))],
        ),
        child: child,
      );
}

class ChipBox extends StatelessWidget {
  const ChipBox(this.text, {super.key, this.gold = false, this.onTap});
  final String text;
  final bool gold;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    Widget c = Container(
      constraints: BoxConstraints(minHeight: onTap != null ? 48 : 34),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: gold ? C.gold : const Color(0x29FFFFFF), borderRadius: BorderRadius.circular(999)),
      child: CGText(text, maxLines: 1, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15, color: gold ? const Color(0xFF3A2A00) : Colors.white)),
    );
    if (onTap != null) {
      c = Semantics(container: true, button: true, label: text, excludeSemantics: true, onTap: onTap, child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onTap, child: c));
    }
    return c;
  }
}

enum NoticeKind { warn, ok, no, plain }

class NoticeBox extends StatelessWidget {
  const NoticeBox(this.text, {super.key, this.kind = NoticeKind.warn, this.domFallback = true, this.margin = const EdgeInsets.symmetric(vertical: 10)});
  final String text;
  final NoticeKind kind;
  final bool domFallback;
  final EdgeInsets margin;
  @override
  Widget build(BuildContext context) {
    final (bg, bd) = switch (kind) {
      NoticeKind.warn => (const Color(0xFFFFF7E0), C.gold),
      NoticeKind.ok => (const Color(0xFFE9F8EF), C.green),
      NoticeKind.no => (const Color(0xFFFDECEC), C.red),
      NoticeKind.plain => (const Color(0xFFFFF7E0), C.gold),
    };
    return Container(
      width: double.infinity,
      margin: margin,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: bd, width: 2)),
      child: CGText(text, domFallback: domFallback, style: const TextStyle(fontWeight: FontWeight.w700, color: C.ink)),
    );
  }
}

class Muted extends StatelessWidget {
  const Muted(this.text, {super.key, this.center = false, this.size = 14.5, this.color = C.muted, this.domFallback = false});
  final String text;
  final bool center;
  final double size;
  final Color color;
  final bool domFallback;
  @override
  Widget build(BuildContext context) => CGText(text,
      domFallback: domFallback, textAlign: center ? TextAlign.center : TextAlign.start, style: TextStyle(color: color, fontSize: size));
}

class H1 extends StatelessWidget {
  const H1(this.text, {super.key, this.color = C.ink, this.center = false, this.size = 23});
  final String text;
  final Color color;
  final bool center;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
        header: true,
        child: CGText(text,
            domFallback: true,
            textAlign: center ? TextAlign.center : TextAlign.start,
            style: TextStyle(fontSize: size, fontWeight: FontWeight.w800, color: color, height: 1.3)),
      );
}

class H2 extends StatelessWidget {
  const H2(this.text, {super.key, this.color = C.ink});
  final String text;
  final Color color;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Semantics(header: true, child: CGText(text, style: TextStyle(fontSize: 18.5, fontWeight: FontWeight.w800, color: color))),
      );
}

/// 위에 빨강·하양·초록 줄무늬 (snow-top)
class SnowTop extends StatelessWidget {
  const SnowTop({super.key});
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: SizedBox(height: 6, width: double.infinity, child: CustomPaint(painter: _StripePainter())),
      );
}

class _StripePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const cs = [C.red, Colors.white, C.green, Colors.white];
    var x = 0.0, i = 0;
    while (x < size.width) {
      canvas.drawRect(Rect.fromLTWH(x, 0, 16, size.height), Paint()..color = cs[i % 4]);
      x += 16;
      i++;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 학생 페이지 틀: 배경 그라데이션, 안전 영역(노치·홈 표시줄), 가운데 최대 480px, 세로 스크롤.
/// 핀치 확대는 막지 않는다(브라우저 확대는 viewport meta 로 허용).
class PageShell extends StatelessWidget {
  const PageShell({super.key, required this.children, this.bottom, this.top, this.maxWidth = 480, this.overlay, this.padding = const EdgeInsets.fromLTRB(12, 12, 12, 20), this.controller});
  final List<Widget> children;
  final Widget? bottom;

  /// 스크롤해도 위에 붙어 있는 줄(공지 띠)
  final Widget? top;
  final double maxWidth;
  final List<Widget>? overlay;
  final EdgeInsets padding;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(gradient: kBgGradient),
      child: Stack(children: [
        SafeArea(
          child: Column(children: [
            if (top != null)
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: top),
                ),
              ),
            Expanded(
              child: SingleChildScrollView(
                controller: controller,
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: Padding(
                      padding: padding,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                    ),
                  ),
                ),
              ),
            ),
            if (bottom != null)
              Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxWidth),
                  child: Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8), child: bottom),
                ),
              ),
          ]),
        ),
        ...?overlay,
      ]),
    );
  }
}

/// 토스트 (화면 아래 잠깐 뜨는 글)
class Toast {
  Toast._();
  static final ValueNotifier<String?> message = ValueNotifier<String?>(null);
  static Timer? _t;
  static void show(String msg, [int ms = 2600]) {
    message.value = msg;
    _t?.cancel();
    _t = Timer(Duration(milliseconds: ms), () => message.value = null);
  }
}

class ToastHost extends StatelessWidget {
  const ToastHost({super.key});
  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context).bottom;
    return ValueListenableBuilder<String?>(
      valueListenable: Toast.message,
      builder: (context, m, _) => IgnorePointer(
        child: AnimatedSlide(
          offset: m == null ? const Offset(0, 2) : Offset.zero,
          duration: const Duration(milliseconds: 250),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: m == null
                ? const SizedBox.shrink()
                : Container(
                    margin: EdgeInsets.fromLTRB(16, 0, 16, 18 + pad),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                    decoration: BoxDecoration(color: const Color(0xEB14141E), borderRadius: BorderRadius.circular(14)),
                    child: Semantics(
                      liveRegion: true,
                      container: true,
                      label: 'toast: $m',
                      child: CGText(m, domFallback: true, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 15.5)),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// 확인 창 (legacy confirm() 과 같은 문구)
Future<bool> confirmBox(BuildContext context, String text, {String ok = '확인', String cancel = '취소'}) async {
  final r = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (c) => Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          CGText(text, domFallback: true, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: Btn(cancel, kind: BtnKind.ghost, onTap: () => Navigator.of(c).pop(false))),
            const SizedBox(width: 10),
            Expanded(child: Btn(ok, onTap: () => Navigator.of(c).pop(true))),
          ]),
        ]),
      ),
    ),
  );
  return r == true;
}

/// 아래에서 올라오는 시트(도움말·도와주세요). 최대 높이 화면의 86%.
Future<T?> bottomSheet<T>(BuildContext context, WidgetBuilder builder, {double maxFactor = .86}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '닫기',
    barrierColor: const Color(0x8C050F1E),
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (c, a, b) {
      final mq = MediaQuery.of(c);
      return Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 480, maxHeight: mq.size.height * maxFactor),
          child: Material(
            color: Colors.white,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            child: SafeArea(
              top: false,
              child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 14, 14), child: builder(c)),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (c, a, b, child) => SlideTransition(
      position: Tween(begin: const Offset(0, .15), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOut)),
      child: FadeTransition(opacity: a, child: child),
    ),
  );
}

/// 둥근 사각 아이콘 버튼 (×, ? 등) 44~48px
class SquareBtn extends StatelessWidget {
  const SquareBtn(this.label, {super.key, required this.onTap, this.semantic, this.bg = C.ghost, this.fg = C.ink, this.size = 48, this.circle = false, this.border});
  final String label;
  final String? semantic;
  final VoidCallback onTap;
  final Color bg, fg;
  final double size;
  final bool circle;
  final Color? border;
  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        button: true,
        label: semantic ?? label,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              shape: circle ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: circle ? null : BorderRadius.circular(12),
              border: border == null ? null : Border.all(color: border!, width: 2),
            ),
            child: CGText(label, style: TextStyle(color: fg, fontWeight: FontWeight.w900, fontSize: 19)),
          ),
        ),
      );
}
