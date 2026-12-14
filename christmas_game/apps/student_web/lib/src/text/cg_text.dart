// 화면의 모든 글은 이 위젯으로 그린다: 일반 글 + 이모지(그림) + 글꼴 범위 검사.
// - 사용자·관리자 입력 글도 그냥 문자열(Flutter Text 는 HTML 을 해석하지 않는다).
// - 이모지 → 아틀라스 그림(WidgetSpan). 모르는 이모지 → 회색 자리표시.
// - 확장 한글 → 확장 글꼴을 불러와 다시 그림.
// - 글꼴에 없는 글자(러시아어·중국어·희귀 기호): domFallback=true 이면 DomText(기기 글꼴)로, 아니면 '□' 자리표시.
import 'package:flutter/widgets.dart';

import 'dom_text.dart';
import 'emoji.dart';
import 'fonts.dart';

class CGText extends StatelessWidget {
  const CGText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
    this.softWrap,
    this.domFallback = false,
    this.semanticsLabel,
  });

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;
  final bool domFallback;
  final String? semanticsLabel;

  static final Listenable _deps = Listenable.merge([FontService.extLoaded, EmojiAtlas.ready]);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(listenable: _deps, builder: (context, _) => _build(context));
  }

  Widget _build(BuildContext context) {
    final seg = segment(text);
    final base = DefaultTextStyle.of(context).style.merge(style);
    if (seg.hasUnsupported && domFallback) {
      return DomText(text, style: base, textAlign: textAlign ?? TextAlign.start, maxLines: maxLines);
    }
    final fs = base.fontSize ?? 16;
    if (!seg.hasEmoji) {
      final t = seg.segs.isEmpty ? '' : seg.segs.map((s) => s.text).join();
      return Text(t,
          style: style,
          textAlign: textAlign,
          maxLines: maxLines,
          overflow: overflow,
          softWrap: softWrap,
          semanticsLabel: semanticsLabel ?? (t == text ? null : text));
    }
    final size = fs * 1.2;
    final spans = <InlineSpan>[
      for (final s in seg.segs)
        if (s.kind == SegKind.text)
          TextSpan(text: s.text)
        else
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: fs * .04),
              child: EmojiImage(index: s.kind == SegKind.emoji ? s.index : -1, size: size),
            ),
          ),
    ];
    return Text.rich(
      TextSpan(children: spans),
      style: style,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
      softWrap: softWrap,
      semanticsLabel: semanticsLabel ?? text,
    );
  }
}
