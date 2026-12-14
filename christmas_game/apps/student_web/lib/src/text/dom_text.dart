// 진짜 DOM 글자(<div> + textContent, 기기 글꼴)로 그리는 글.
// 러시아어·중국어 도움말처럼 번들 글꼴(CGKorean)에 없는 글자는 Flutter 캔버스가 아니라 브라우저가 기기 글꼴로 그린다.
// → 어떤 글자든 보이고, 엔진의 대체 글꼴 내려받기(fonts.gstatic.com)가 일어나지 않는다.
// 크기: 같은 너비·글꼴의 보이지 않는 DOM 요소로 높이를 재서 Flutter 배치에 알려 준다.
// 터치: pointer-events:none 이라 아래 Flutter 버튼이 그대로 눌린다. innerHTML 은 쓰지 않는다(textContent 만).
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

String _css(Color c) =>
    'rgba(${(c.r * 255).round()},${(c.g * 255).round()},${(c.b * 255).round()},${c.a.toStringAsFixed(3)})';

class DomText extends StatelessWidget {
  const DomText(this.text, {super.key, this.style, this.lang, this.textAlign = TextAlign.start, this.maxLines});
  final String text;
  final TextStyle? style;
  final String? lang;
  final TextAlign textAlign;
  final int? maxLines;

  static int created = 0;

  String _style(TextStyle s, double? width) {
    final fs = s.fontSize ?? 16;
    final lh = s.height ?? 1.35;
    final fw = (s.fontWeight ?? FontWeight.w400).value;
    final align = switch (textAlign) {
      TextAlign.center => 'center',
      TextAlign.right || TextAlign.end => 'right',
      _ => 'left',
    };
    final clamp = maxLines == null
        ? 'white-space:pre-wrap;'
        : (maxLines == 1
            ? 'white-space:nowrap;overflow:hidden;text-overflow:ellipsis;'
            : 'display:-webkit-box;-webkit-box-orient:vertical;-webkit-line-clamp:$maxLines;overflow:hidden;');
    return 'margin:0;padding:0;box-sizing:border-box;'
        'font-family:system-ui,-apple-system,"Segoe UI",Roboto,"Noto Sans","Apple SD Gothic Neo","Malgun Gothic",sans-serif;'
        'font-size:${fs}px;line-height:$lh;font-weight:$fw;color:${_css(s.color ?? const Color(0xFF1D2433))};'
        'text-align:$align;word-break:keep-all;overflow-wrap:anywhere;$clamp'
        'pointer-events:none;user-select:none;-webkit-user-select:none;'
        '${width != null ? 'width:${width}px;' : ''}';
  }

  Size _measure(TextStyle s, double maxWidth) {
    final div = web.document.createElement('div') as web.HTMLElement;
    final finite = maxWidth.isFinite;
    div.setAttribute('style', '${_style(s, finite ? maxWidth : null)}position:absolute;left:-10000px;top:0;visibility:hidden;'
        '${finite ? '' : 'width:max-content;'}');
    if (lang != null) div.setAttribute('lang', lang!);
    div.textContent = text;
    web.document.body!.append(div);
    final r = div.getBoundingClientRect();
    // 내용 너비(줄바꿈 없는 자연 너비) — 왼쪽 정렬 짧은 글은 그만큼만 차지
    div.style.setProperty('width', 'max-content');
    final natural = div.getBoundingClientRect().width;
    div.remove();
    final w = finite ? (natural < maxWidth ? natural : maxWidth) : natural;
    return Size(w.ceilToDouble() + 1, r.height.ceilToDouble());
  }

  @override
  Widget build(BuildContext context) {
    final s = DefaultTextStyle.of(context).style.merge(style);
    return LayoutBuilder(builder: (context, c) {
      final size = _measure(s, c.maxWidth);
      final w = textAlign == TextAlign.start || textAlign == TextAlign.left || !c.maxWidth.isFinite ? size.width : c.maxWidth;
      return Semantics(
        label: text,
        child: SizedBox(
          width: w,
          height: size.height,
          child: ExcludeSemantics(
            child: HtmlElementView.fromTagName(
              key: ValueKey('$text|${s.fontSize}|$w|${s.color}'),
              tagName: 'div',
              isVisible: true,
              onElementCreated: (Object el) {
                created++;
                final e = el as web.HTMLElement;
                e.setAttribute('style', '${_style(s, w)}height:${size.height}px;');
                e.setAttribute('data-cg-dom-text', '1');
                if (lang != null) e.setAttribute('lang', lang!);
                e.textContent = text;
              },
            ),
          ),
        ),
      );
    });
  }
}

/// 테스트용: 지금 문서에 있는 DOM 글자 수
int domTextCount() => web.document.querySelectorAll('[data-cg-dom-text]').length;

