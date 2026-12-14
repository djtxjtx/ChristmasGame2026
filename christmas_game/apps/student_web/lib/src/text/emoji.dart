// 이모지 → 그림(아틀라스 한 장). Flutter Web 에서 컬러 이모지 글꼴을 쓰지 않는다.
// 아틀라스: assets/emoji/emoji_atlas.webp + emoji_index.json (tool/emoji/build_emoji.py 로 만듦, Twemoji CC BY 4.0).
// 모르는 이모지는 회색 둥근 칸(자리표시)으로 그린다 — 대체 글꼴을 내려받지 않는다.
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'fonts.dart';

const int _fe0f = 0xFE0F;
const int _zwj = 0x200D;

class EmojiAtlas {
  EmojiAtlas._();

  static final ValueNotifier<bool> ready = ValueNotifier<bool>(false);
  static ui.Image? image;
  static int cell = 96;
  static int cols = 16;
  static Map<String, int> items = const {};
  static List<String> picker = const [];
  static int maxLen = 1;
  static Future<void>? _loading;

  static Future<void> load() => _loading ??= () async {
        try {
          final idx = jsonDecode(await rootBundle.loadString('assets/emoji/emoji_index.json')) as Map<String, dynamic>;
          cell = idx['cell'] as int;
          cols = idx['cols'] as int;
          items = (idx['items'] as Map<String, dynamic>).map((k, v) => MapEntry(k, v as int));
          picker = (idx['picker'] as List).cast<String>();
          maxLen = items.keys.fold<int>(1, (m, k) => k.runes.length > m ? k.runes.length : m);
          final bytes = await rootBundle.load('assets/emoji/${idx['image']}');
          final codec = await ui.instantiateImageCodec(bytes.buffer.asUint8List());
          image = (await codec.getNextFrame()).image;
          ready.value = true;
        } catch (e) {
          debugPrint('이모지 그림을 불러오지 못했어요: $e');
          ready.value = true; // 자리표시로 그린다
        }
      }();

  static int? indexOf(String emoji) => items[String.fromCharCodes(emoji.runes.where((c) => c != _fe0f))];
}

/// 이모지처럼 보이는(그러나 아틀라스에 없는) 코드 포인트
bool isEmojiLike(int cp) =>
    (cp >= 0x1F000 && cp <= 0x1FAFF) ||
    (cp >= 0x2600 && cp <= 0x27BF) ||
    (cp >= 0x2B00 && cp <= 0x2BFF) ||
    (cp >= 0x2300 && cp <= 0x23FF) ||
    (cp >= 0x2190 && cp <= 0x21FF) ||
    cp == 0x00A9 || cp == 0x00AE || cp == 0x2122 || cp == 0x3030 || cp == 0x303D || cp == 0x3297 || cp == 0x3299;

bool _isJoinerPart(int cp) =>
    cp == _fe0f || cp == 0xFE0E || cp == 0x20E3 || (cp >= 0x1F3FB && cp <= 0x1F3FF) || (cp >= 0xE0020 && cp <= 0xE007F);

enum SegKind { text, emoji, unknownEmoji }

class Seg {
  Seg(this.kind, this.text, [this.index = -1]);
  final SegKind kind;
  String text;
  final int index;
}

class Segmented {
  Segmented(this.segs, this.hasUnsupported, this.needsExt);
  final List<Seg> segs;

  /// 글꼴에도 이모지 그림에도 없는 글자(러시아어·중국어·희귀 기호 등)가 있었나
  final bool hasUnsupported;

  /// 확장 한글 글꼴이 필요한데 아직 오지 않았나(그 자리는 전각 공백)
  final bool needsExt;
  bool get hasEmoji => segs.any((s) => s.kind != SegKind.text);
}

/// 문자열을 글/이모지 조각으로 나눈다. 글에서 그릴 수 없는 글자는 '□'(자리표시)로 바꾼다.
Segmented segment(String text) {
  final cps = text.runes.toList();
  final out = <Seg>[];
  var unsupported = false, needsExt = false;
  final sb = StringBuffer();
  void flush() {
    if (sb.isNotEmpty) {
      out.add(Seg(SegKind.text, sb.toString()));
      sb.clear();
    }
  }

  final extReady = FontService.extLoaded.value;
  var i = 0;
  while (i < cps.length) {
    final cp = cps[i];
    if (cp == _fe0f || cp == 0xFE0E || cp == _zwj) {
      i++;
      continue;
    }
    // 1) 아틀라스에서 가장 긴 조합
    int? hitIdx;
    var hitEnd = -1, hitLen = 0;
    if (cp >= 0x80 && EmojiAtlas.items.isNotEmpty) {
      final seq = <int>[];
      var j = i;
      while (j < cps.length && seq.length < EmojiAtlas.maxLen) {
        if (cps[j] != _fe0f) {
          seq.add(cps[j]);
          final idx = EmojiAtlas.items[String.fromCharCodes(seq)];
          if (idx != null) {
            hitIdx = idx;
            hitEnd = j;
            hitLen = seq.length;
          }
        }
        j++;
      }
    }
    final nextIsFe0f = i + 1 < cps.length && cps[i + 1] == _fe0f;
    if (hitIdx != null && !(hitLen == 1 && FontService.isBasic(cp) && !nextIsFe0f)) {
      flush();
      out.add(Seg(SegKind.emoji, String.fromCharCodes(cps.sublist(i, hitEnd + 1)), hitIdx));
      i = hitEnd + 1;
      while (i < cps.length && cps[i] == _fe0f) {
        i++;
      }
      continue;
    }
    // 2) 글꼴 글자
    final g = FontService.classify(cp);
    if (g == Glyph.basic) {
      sb.writeCharCode(cp);
      i++;
      continue;
    }
    if (g == Glyph.ext) {
      if (extReady) {
        sb.writeCharCode(cp);
      } else {
        sb.write('　');
        needsExt = true;
      }
      i++;
      continue;
    }
    // 3) 모르는 이모지(아틀라스에 없음) → 자리표시 한 칸 (조합 문자까지 함께 먹는다)
    if (isEmojiLike(cp) || nextIsFe0f) {
      flush();
      var j = i + 1;
      while (j < cps.length) {
        if (_isJoinerPart(cps[j])) {
          j++;
        } else if (cps[j] == _zwj && j + 1 < cps.length) {
          j += 2;
        } else if (cp >= 0x1F1E6 && cp <= 0x1F1FF && j == i + 1 && cps[j] >= 0x1F1E6 && cps[j] <= 0x1F1FF) {
          j++;
        } else {
          break;
        }
      }
      out.add(Seg(SegKind.unknownEmoji, String.fromCharCodes(cps.sublist(i, j))));
      i = j;
      continue;
    }
    if (_isJoinerPart(cp) || (cp >= 0x0300 && cp <= 0x036F) || cp < 0x20) {
      i++; // 결합 문자·제어 문자는 버린다
      continue;
    }
    unsupported = true;
    sb.write('□');
    i++;
  }
  flush();
  if (needsExt) FontService.loadExt();
  return Segmented(out, unsupported, needsExt);
}

/// 아틀라스의 이모지 한 칸을 그린다. 아틀라스가 없거나 모르는 이모지면 회색 둥근 칸.
class EmojiImage extends StatelessWidget {
  const EmojiImage({super.key, required this.index, required this.size, this.label});
  final int index;
  final double size;
  final String? label;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: EmojiAtlas.ready,
      builder: (context, _, _) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _EmojiPainter(index, EmojiAtlas.image)),
      ),
    );
  }
}

class _EmojiPainter extends CustomPainter {
  _EmojiPainter(this.index, this.image);
  final int index;
  final ui.Image? image;

  @override
  void paint(Canvas canvas, Size size) {
    final img = image;
    if (index < 0 || img == null) {
      if (EmojiAtlas.ready.value) {
        final r = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.width * .22));
        canvas.drawRRect(r.deflate(size.width * .08), Paint()..color = const Color(0x55808a99));
      }
      return;
    }
    final c = EmojiAtlas.cell.toDouble();
    final src = Rect.fromLTWH((index % EmojiAtlas.cols) * c, (index ~/ EmojiAtlas.cols) * c, c, c);
    canvas.drawImageRect(img, src, Offset.zero & size, Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(_EmojiPainter old) => old.index != index || old.image != image;
}

/// 이모지 하나를 큰 그림으로 (예: 🎄 56px). 아틀라스에 없으면 자리표시.
class Emoji extends StatelessWidget {
  const Emoji(this.emoji, {super.key, this.size = 24});
  final String emoji;
  final double size;
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: EmojiAtlas.ready,
      builder: (context, _, _) => Semantics(
        label: emoji,
        child: EmojiImage(index: EmojiAtlas.indexOf(emoji) ?? -1, size: size),
      ),
    );
  }
}
