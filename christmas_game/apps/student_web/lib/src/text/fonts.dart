// 글꼴 범위 검사 + 확장 한글 글꼴(CGKoreanExt) 지연 로딩.
// - 기본 글꼴 CGKorean(KS X 1001 한글 2,350자 + 기호·영문)은 앱과 함께 받는다(pubspec fonts).
// - 화면에 보일 글(학생 이름·관리자 입력 글·공지)에 기본 글꼴에 없는 현대 한글 음절이 있으면
//   CGKoreanExt 를 같은 서버의 assets 주소에서 한 번만 받아 등록하고 화면을 다시 그린다.
// - 엔진의 글꼴 대체(Noto 내려받기)가 일어나지 않도록, 확장 글꼴이 오기 전에는 그 글자 자리를 전각 공백으로 둔다.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'font_coverage.g.dart';

const String kFontFamily = 'CGKorean';
const String kFontFamilyExt = 'CGKoreanExt';

bool _inRanges(List<int> r, int cp) {
  var lo = 0, hi = r.length ~/ 2 - 1;
  while (lo <= hi) {
    final mid = (lo + hi) >> 1;
    final a = r[mid * 2], b = r[mid * 2 + 1];
    if (cp < a) {
      hi = mid - 1;
    } else if (cp > b) {
      lo = mid + 1;
    } else {
      return true;
    }
  }
  return false;
}

enum Glyph { basic, ext, none }

class FontService {
  FontService._();

  static final ValueNotifier<bool> extLoaded = ValueNotifier<bool>(false);
  static Future<void>? _loading;
  static int extLoadCount = 0;

  static bool isBasic(int cp) => cp == 0x0A || cp == 0x09 || _inRanges(kBasicRanges, cp);
  static bool isExt(int cp) => _inRanges(kExtRanges, cp);

  static Glyph classify(int cp) {
    if (isBasic(cp)) return Glyph.basic;
    if (isExt(cp)) return Glyph.ext;
    return Glyph.none;
  }

  /// 글자가 그려질 수 있나(확장 글꼴 포함, 로딩 여부 무관)
  static bool covered(int cp) => isBasic(cp) || isExt(cp);

  /// 확장 글꼴이 필요한 글자가 있으면 로딩을 시작한다. 이미 있으면 true.
  static bool ensureFor(String text) {
    if (extLoaded.value) return true;
    for (final cp in text.runes) {
      if (cp >= 0xAC00 && cp <= 0xD7A3 && !isBasic(cp)) {
        loadExt();
        return false;
      }
    }
    return true;
  }

  static Future<void> loadExt() {
    return _loading ??= () async {
      try {
        final loader = FontLoader(kFontFamilyExt)
          ..addFont(rootBundle.load('assets/fonts_ext/CGKoreanExt-Regular.otf'))
          ..addFont(rootBundle.load('assets/fonts_ext/CGKoreanExt-Bold.otf'));
        await loader.load();
        extLoadCount++;
        extLoaded.value = true;
      } catch (e) {
        debugPrint('확장 글꼴을 불러오지 못했어요: $e');
        _loading = null;
      }
    }();
  }
}
