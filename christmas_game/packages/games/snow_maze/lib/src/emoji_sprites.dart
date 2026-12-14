/// 게임 그림판(CustomPainter) 안에서 쓰는 이모지 그림.
///
/// Flutter Web 은 컬러 이모지 글꼴을 쓰지 않으므로(학생 앱은 이모지 아틀라스를 쓴다) 게임 그림판에 그리는
/// 이모지는 이 패키지 `assets/emoji/<코드>.png` (Twemoji, CC BY 4.0) 로 그린다. 필요한 몇 장만 넣어
/// 게임 조각을 작게 유지한다. 그림을 아직 못 불러왔으면 그 자리는 비워 둔다(로드는 카운트다운 동안 끝난다).
library;

import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class EmojiSprites {
  EmojiSprites(this.assetDir);

  /// 예: `ctx.asset('emoji/')`
  final String assetDir;
  final Map<String, ui.Image> _img = {};
  final _paint = Paint()..filterQuality = FilterQuality.medium;

  static String keyOf(String e) => e.runes.where((c) => c != 0xFE0F).map((c) => c.toRadixString(16)).join('-');

  bool get isEmpty => _img.isEmpty;
  bool has(String e) => _img.containsKey(keyOf(e));

  /// 그림을 불러온다 (실패한 것은 건너뜀). 기다리지 않아도 된다.
  Future<void> load(Iterable<String> emojis) async {
    for (final e in emojis) {
      final k = keyOf(e);
      if (_img.containsKey(k)) continue;
      try {
        final data = await rootBundle.load('$assetDir$k.png');
        final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
        _img[k] = (await codec.getNextFrame()).image;
      } catch (_) {
        // 그림이 없으면 그리지 않는다.
      }
    }
  }

  /// [center] 에 한 변 [size] 인 이모지.
  void draw(Canvas c, String e, Offset center, double size, {double opacity = 1}) {
    final img = _img[keyOf(e)];
    if (img == null || size <= 0) return;
    _paint.color = Color.fromRGBO(0, 0, 0, opacity.clamp(0.0, 1.0));
    c.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
        Rect.fromCenter(center: center, width: size, height: size), _paint);
  }

  List<(bool, String)> _segments(String text) {
    final out = <(bool, String)>[];
    final sb = StringBuffer();
    final rs = text.runes.toList();
    for (var i = 0; i < rs.length; i++) {
      final r = rs[i];
      if (r == 0xFE0F) continue;
      final s = String.fromCharCode(r);
      if (r > 0x2000 && has(s)) {
        if (sb.isNotEmpty) out.add((false, sb.toString()));
        sb.clear();
        out.add((true, s));
      } else {
        sb.writeCharCode(r);
      }
    }
    if (sb.isNotEmpty) out.add((false, sb.toString()));
    return out;
  }

  /// 이모지가 섞인 한 줄의 폭.
  double measure(String text, TextStyle style) {
    var w = 0.0;
    final fs = style.fontSize ?? 16;
    for (final (isEmoji, s) in _segments(text)) {
      if (isEmoji) {
        w += fs * 1.2;
      } else {
        w += (TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr)..layout()).width;
      }
    }
    return w;
  }

  /// 이모지가 섞인 한 줄을 [center] 가운데에 그린다. [stroke] 가 있으면 글자 테두리.
  void drawText(Canvas c, String text, Offset center, TextStyle style, {Color? stroke, double opacity = 1}) {
    final fs = style.fontSize ?? 16;
    final segs = _segments(text);
    final painters = <TextPainter?>[];
    var w = 0.0;
    final st = opacity < 1 ? style.copyWith(color: (style.color ?? const Color(0xFFFFFFFF)).withValues(alpha: opacity)) : style;
    for (final (isEmoji, s) in segs) {
      if (isEmoji) {
        painters.add(null);
        w += fs * 1.2;
      } else {
        final tp = TextPainter(text: TextSpan(text: s, style: st), textDirection: TextDirection.ltr)..layout();
        painters.add(tp);
        w += tp.width;
      }
    }
    var x = center.dx - w / 2;
    for (var i = 0; i < segs.length; i++) {
      final tp = painters[i];
      if (tp == null) {
        draw(c, segs[i].$2, Offset(x + fs * 0.6, center.dy), fs * 1.1, opacity: opacity);
        x += fs * 1.2;
      } else {
        final o = Offset(x, center.dy - tp.height / 2);
        if (stroke != null) {
          final sp = TextPainter(
              text: TextSpan(
                  text: segs[i].$2,
                  style: st.copyWith(
                      foreground: Paint()
                        ..style = PaintingStyle.stroke
                        ..strokeWidth = 4
                        ..color = stroke.withValues(alpha: stroke.a * opacity))),
              textDirection: TextDirection.ltr)
            ..layout();
          sp.paint(c, o);
        }
        tp.paint(c, o);
        x += tp.width;
      }
    }
  }
}
