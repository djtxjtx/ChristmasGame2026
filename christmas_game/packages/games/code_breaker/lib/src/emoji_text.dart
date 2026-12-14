/// 이모지 → 그림 (Twemoji PNG, CC BY 4.0, 이 게임 패키지 assets/emoji/ 에 필요한 것만).
/// Flutter Web 에서 컬러 이모지 글꼴을 내려받지 않도록 글자 속 이모지를 그림으로 바꿔 그린다.
library;

import 'package:flutter/widgets.dart';

import 'emoji_assets.g.dart';

bool _isEmojiCp(int cp) =>
    (cp >= 0x1F000 && cp <= 0x1FAFF) ||
    (cp >= 0x2600 && cp <= 0x27BF) ||
    (cp >= 0x2B00 && cp <= 0x2BFF) ||
    (cp >= 0x2300 && cp <= 0x23FF) ||
    (cp >= 0x2190 && cp <= 0x21FF);

/// 글자를 (글자, 이모지 그림 이름) 조각으로 나눈다. 그림 이름이 null 이면 보통 글자.
List<(String, String?)> splitEmoji(String s) {
  final out = <(String, String?)>[];
  final text = StringBuffer();
  final cps = s.runes.toList();
  var i = 0;
  while (i < cps.length) {
    final cp = cps[i];
    if (_isEmojiCp(cp)) {
      final cl = <int>[cp];
      var j = i + 1;
      while (j < cps.length && (cps[j] == 0xFE0F || cps[j] == 0x200D || (cl.last == 0x200D))) {
        cl.add(cps[j]);
        j++;
      }
      final key = cl.where((c) => c != 0xFE0F).map((c) => c.toRadixString(16)).join('-');
      if (kEmojiAssets.contains(key)) {
        if (text.isNotEmpty) {
          out.add((text.toString(), null));
          text.clear();
        }
        out.add((String.fromCharCodes(cl), key));
        i = j;
        continue;
      }
    }
    text.writeCharCode(cp);
    i++;
  }
  if (text.isNotEmpty) out.add((text.toString(), null));
  return out;
}

String emojiAsset(String key) => 'packages/$kEmojiPackage/assets/emoji/$key.png';

/// 이모지 하나를 그림으로.
class EmojiImage extends StatelessWidget {
  const EmojiImage(this.emoji, {super.key, required this.size});
  final String emoji;
  final double size;
  @override
  Widget build(BuildContext context) {
    final parts = splitEmoji(emoji);
    final key = parts.isNotEmpty ? parts.first.$2 : null;
    if (key == null) {
      return SizedBox(
        width: size,
        height: size,
        child: Center(
          child: Text(emoji, style: TextStyle(fontSize: size * 0.8)),
        ),
      );
    }
    return Image.asset(
      emojiAsset(key),
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
    );
  }
}

/// 이모지가 섞인 글자. 이모지는 글자 크기만 한 그림으로.
class EmojiText extends StatelessWidget {
  const EmojiText(this.text, {super.key, this.style, this.textAlign = TextAlign.center, this.maxLines});
  final String text;
  final TextStyle? style;
  final TextAlign textAlign;
  final int? maxLines;
  @override
  Widget build(BuildContext context) {
    final st = DefaultTextStyle.of(context).style.merge(style);
    final fs = st.fontSize ?? 14;
    return Text.rich(
      TextSpan(
        children: [
          for (final (t, key) in splitEmoji(text))
            if (key == null)
              TextSpan(text: t)
            else
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Image.asset(emojiAsset(key), width: fs * 1.15, height: fs * 1.15, gaplessPlayback: true),
              ),
        ],
      ),
      style: st,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
    );
  }
}
