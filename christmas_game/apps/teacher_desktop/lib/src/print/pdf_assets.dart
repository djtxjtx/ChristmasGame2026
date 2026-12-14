/// PDF 글꼴·글자 정리.
///
/// - 글꼴: Pretendard 서브셋 **CGKorean**(KS X 1001 한글 2,350자 + 기호·영문) Regular/Bold 를 기본으로,
///   나머지 현대 한글 음절은 **CGKoreanExt** 로 대체(`fontFallback`). 학생 웹과 같은 글꼴을 `pdf` 패키지가 읽을 수 있게
///   TrueType 으로 바꾼 것(`tool/fonts/make_print_ttf.py`) — `assets/fonts/print/`. PDF 에는 쓴 글자만 잘라 넣는다(pdf 패키지 기본).
/// - 라이선스: SIL Open Font License 1.1 (`assets/fonts/print/Pretendard-LICENSE.txt`). 앱의 라이선스 목록(LicenseRegistry)과
///   PDF 문서 정보(Subject)에 고지한다.
/// - [PdfAssets.clean]: 제어 문자·방향 바꾸기 문자 제거, 이모지 제거(PDF 글꼴에 없음), 두 글꼴 어디에도 없는 글자는 '□' 로
///   (글자가 빈칸·두부(tofu)로 보이지 않게). PDF 글은 HTML 이 아니므로 이스케이프는 필요 없다.
library;


import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

const String printFontDir = 'assets/fonts/print';

const String fontLicenseNotice =
    'Fonts: CGKorean / CGKoreanExt (subset of Pretendard, Copyright (c) 2021 Kil Hyung-jin, with Reserved Font Name Pretendard) '
    '— SIL Open Font License 1.1';

class PdfAssets {
  final pw.Font regular;
  final pw.Font bold;
  final pw.Font extRegular;
  final pw.Font extBold;
  final Set<int> _known;

  PdfAssets._(this.regular, this.bold, this.extRegular, this.extBold, this._known);

  static Future<PdfAssets>? _cached;

  /// 앱 asset 에서 읽는다(한 번만).
  static Future<PdfAssets> load() => _cached ??= _loadBundle();

  static Future<PdfAssets> _loadBundle() async {
    _registerLicense();
    Future<ByteData> f(String n) => rootBundle.load('$printFontDir/$n');
    return fromBytes(
      regular: await f('CGKorean-Regular.ttf'),
      bold: await f('CGKorean-Bold.ttf'),
      extRegular: await f('CGKoreanExt-Regular.ttf'),
      extBold: await f('CGKoreanExt-Bold.ttf'),
    );
  }

  /// 테스트·도구용: 글꼴 바이트에서 바로.
  static PdfAssets fromBytes({required ByteData regular, required ByteData bold, required ByteData extRegular, required ByteData extBold}) {
    final known = <int>{};
    for (final b in [regular, extRegular]) {
      known.addAll(TtfParser(b).charToGlyphIndexMap.keys);
    }
    return PdfAssets._(pw.Font.ttf(regular), pw.Font.ttf(bold), pw.Font.ttf(extRegular), pw.Font.ttf(extBold), known);
  }

  static bool _licensed = false;
  static void _registerLicense() {
    if (_licensed) return;
    _licensed = true;
    LicenseRegistry.addLicense(() async* {
      final text = await rootBundle.loadString('$printFontDir/Pretendard-LICENSE.txt');
      yield LicenseEntryWithLineBreaks(const ['CGKorean (Pretendard subset) — PDF 인쇄 글꼴'], text);
    });
  }

  /// 글꼴이 그 글자를 가지고 있나 (기본 + 확장).
  bool has(int rune) => _known.contains(rune);

  /// 글자 스타일 (굵기별로 맞는 대체 글꼴).
  pw.TextStyle style(double size, {bool bold = false, PdfColor? color, double? letterSpacing, double? lineSpacing}) => pw.TextStyle(
        font: bold ? this.bold : regular,
        fontBold: this.bold,
        fontNormal: regular,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        fontFallback: [if (bold) extBold else extRegular],
        fontSize: size,
        color: color,
        letterSpacing: letterSpacing,
        lineSpacing: lineSpacing,
      );

  pw.ThemeData theme() => pw.ThemeData.withFont(base: regular, bold: bold, fontFallback: [extRegular]);

  /// 인쇄용 글 정리 (설명은 파일 머리말).
  String clean(Object? v) {
    if (v == null) return '';
    final s = v is String ? v : '$v';
    final out = StringBuffer();
    var lastSpace = false;
    for (final r in s.runes) {
      if (r == 0x0A || r == 0x09 || r == 0x0D || r == 0x20 || r == 0xA0 || r == 0x3000) {
        // 줄바꿈·탭은 한 칸 띄움으로 (인쇄 레이아웃은 정해진 칸)
        if (!lastSpace) out.write(' ');
        lastSpace = true;
        continue;
      }
      if (isControl(r)) continue;
      if (!has(r) && isEmoji(r)) continue;
      lastSpace = false;
      out.writeCharCode(has(r) ? r : 0x25A1); // □
    }
    return out.toString().trim();
  }

  /// 늘 지우는 글자: 제어 문자, 폭 없는 글자·방향 바꾸기(U+202A~202E, U+2066~2069), BOM.
  static bool isControl(int r) =>
      r < 0x20 ||
      (r >= 0x7F && r < 0xA0) ||
      (r >= 0x200B && r <= 0x200F) ||
      (r >= 0x2028 && r <= 0x202E) ||
      (r >= 0x2060 && r <= 0x206F) ||
      r == 0xFEFF ||
      (r >= 0xFFF9 && r <= 0xFFFB);

  /// 글꼴에 없으면 지우는 글자: 이모지·변형 선택자·국기·키캡 (PDF 글꼴에는 컬러 이모지가 없다).
  static bool isEmoji(int r) =>
      (r >= 0xFE00 && r <= 0xFE0F) ||
      (r >= 0xE0000 && r <= 0xE007F) ||
      r == 0x20E3 ||
      (r >= 0x1F000 && r <= 0x1FAFF) ||
      (r >= 0x2600 && r <= 0x27BF) ||
      (r >= 0x2300 && r <= 0x23FF) ||
      (r >= 0x2B00 && r <= 0x2BFF);
}
