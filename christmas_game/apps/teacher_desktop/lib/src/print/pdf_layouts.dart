/// 인쇄물별 PDF 레이아웃. 입력은 서버 `/api/admin/print_data/<종류>` JSON 그대로([PdfInput.data]) — 테스트는 고정 데이터로 부른다.
/// 크기·문구는 legacy HTML 인쇄 페이지(packages/server: admin_api._printTags, roster.loginCardsHtml·entrancePosterHtml,
/// final_results.awardsPrintHtml·certificatesHtml, tag_setup.orderSheetHtml, pickup.printPage)를 mm 단위로 옮겼다.
/// HTML 의 이모지 장식(📱 📶 🔑 🔒 🎄 🏆)은 PDF 글꼴에 없어 글자·도형으로 바꾸거나 뺐다.
library;

import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'pdf_assets.dart';
import 'pdf_qr.dart';
import 'print_service.dart';

/// 태그 카드 배치: 2열 카드 / 크게(1열).
enum TagCardStyle { card, large }

/// 태그 카드 종류 거르기: 전부 / 보물만 / 보물 제외.
enum TagKindFilter { all, treasure, normal }

class PdfInput {
  final Map<String, Object?> data;

  /// 그림 주소 → 바이트 (협찬·주최 로고, WebP/PNG/JPG)
  final Map<String, Uint8List> images;
  final PdfAssets assets;

  /// 파일 이름·문서 정보에 쓰는 시각 (테스트에서 고정)
  final DateTime? now;
  const PdfInput({required this.data, this.images = const {}, required this.assets, this.now});
}

typedef PdfBuilder = Future<PrintJob> Function(PdfInput input);

const double mm = PdfPageFormat.mm;

/// 데이터 안의 그림 주소 (event.hosts[].logo, promo.items[].logo).
List<String> collectImageUrls(Map<String, Object?> data) {
  final out = <String>{};
  void scan(Object? list) {
    if (list is! List) return;
    for (final it in list) {
      if (it is Map && it['logo'] is String && (it['logo'] as String).startsWith('/')) out.add(it['logo'] as String);
    }
  }

  final ev = data['event'];
  if (ev is Map) scan(ev['hosts']);
  final pr = data['promo'];
  if (pr is Map) scan(pr['items']);
  return out.toList();
}

// ------------------------------------------------------------------ 공통

final _red = PdfColor.fromHex('#bb2222');
final _red2 = PdfColor.fromHex('#c62828');
final _green = PdfColor.fromHex('#00aa55');
final _grey = PdfColor.fromHex('#555555');
final _light = PdfColor.fromHex('#777777');
final _ink = PdfColor.fromHex('#222222');

List<Map<String, Object?>> _list(Object? v) => [for (final x in (v is List ? v : const [])) if (x is Map) x.cast<String, Object?>()];
Map<String, Object?> _map(Object? v) => v is Map ? v.cast<String, Object?>() : const {};
String _s(Object? v) => v == null ? '' : '$v';

class _Kit {
  final PdfInput input;
  _Kit(this.input);
  PdfAssets get a => input.assets;

  pw.Widget text(Object? v, double size,
      {bool bold = false, PdfColor? color, pw.TextAlign align = pw.TextAlign.center, int? maxLines, double? letterSpacing, double? lineSpacing}) {
    return pw.Text(a.clean(v),
        style: a.style(size, bold: bold, color: color ?? _ink, letterSpacing: letterSpacing, lineSpacing: lineSpacing),
        textAlign: align,
        maxLines: maxLines,
        overflow: maxLines != null ? pw.TextOverflow.clip : null);
  }

  pw.ImageProvider? image(Object? url) {
    if (url is! String) return null;
    final b = input.images[url];
    if (b == null) return null;
    try {
      return pw.MemoryImage(b);
    } catch (_) {
      return null; // 읽을 수 없는 그림은 뺀다
    }
  }

  pw.Widget logo(Object? url, double maxW, double maxH) {
    final im = image(url);
    if (im == null) return pw.SizedBox();
    return pw.ConstrainedBox(
      constraints: pw.BoxConstraints(maxWidth: maxW, maxHeight: maxH),
      child: pw.Image(im, fit: pw.BoxFit.contain),
    );
  }

  /// 협찬·홍보 줄 (print_card 슬롯). 서버 데이터에만 의존 — 하드코딩 없음.
  pw.Widget promo({required double height, required double logoW, required double logoH, double nameSize = 8, double textSize = 7, bool topLine = false, double itemMaxW = 40 * mm}) {
    final p = _map(input.data['promo']);
    final items = _list(p['items']);
    if (p['mode'] == 'hidden' || p['mode'] == null || items.isEmpty) return pw.SizedBox(height: 0);
    final kids = <pw.Widget>[];
    final label = _s(p['label']);
    if (label.isNotEmpty) {
      kids.add(pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 1 * mm),
        decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400, width: 0.5), borderRadius: pw.BorderRadius.circular(1)),
        child: text(label, 6.5, color: PdfColors.grey600),
      ));
    }
    for (final it in items) {
      final row = <pw.Widget>[];
      if (image(it['logo']) != null) row.add(logo(it['logo'], logoW, logoH));
      // 글은 한 줄, 칸을 넘치면 잘림 (HTML: white-space:nowrap; overflow:hidden)
      final textW = image(it['logo']) != null ? itemMaxW - logoW * 0.5 : itemMaxW;
      if (_s(it['name']).isNotEmpty) {
        row.add(pw.ConstrainedBox(constraints: pw.BoxConstraints(maxWidth: textW), child: text(it['name'], nameSize, bold: true, maxLines: 1)));
      }
      if (_s(it['text']).isNotEmpty) {
        row.add(pw.ConstrainedBox(constraints: pw.BoxConstraints(maxWidth: textW), child: text(it['text'], textSize, color: _grey, maxLines: 1)));
      }
      if (row.isEmpty) continue;
      kids.add(pw.Row(mainAxisSize: pw.MainAxisSize.min, children: _gap(row, 1.5 * mm)));
    }
    return pw.Container(
      height: height,
      margin: topLine ? const pw.EdgeInsets.only(top: 3 * mm) : null,
      padding: topLine ? const pw.EdgeInsets.only(top: 2 * mm) : null,
      decoration: topLine ? const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(color: PdfColors.grey300, width: 0.5))) : null,
      alignment: pw.Alignment.center,
      child: pw.ClipRect(child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, children: _gap(kids, 3 * mm))),
    );
  }

  /// 주최·주관(·학원) 표시.
  pw.Widget hosts({double size = 9, double logoW = 30 * mm, double logoH = 10 * mm}) {
    final hs = _list(_map(input.data['event'])['hosts']);
    if (hs.isEmpty) return pw.SizedBox(height: 0);
    return pw.Wrap(
      alignment: pw.WrapAlignment.center,
      spacing: 4 * mm,
      runSpacing: 1 * mm,
      children: [
        for (final h in hs)
          pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
            if (image(h['logo']) != null) pw.Padding(padding: const pw.EdgeInsets.only(right: 2 * mm), child: logo(h['logo'], logoW, logoH)),
            text(h['text'], size),
          ]),
      ],
    );
  }

  String get eventName => _s(_map(input.data['event'])['event_name']);
}

List<pw.Widget> _gap(List<pw.Widget> ws, double g) => [
      for (var i = 0; i < ws.length; i++) ...[if (i > 0) pw.SizedBox(width: g), ws[i]]
    ];

pw.Document _doc(PdfAssets a, String title) => pw.Document(
      title: title,
      author: 'ChristmasGame2026',
      creator: 'ChristmasGame2026 교사용 앱 v4.0',
      subject: fontLicenseNotice,
      theme: a.theme(),
      compress: true,
    );

String _stamp(DateTime? now) {
  final t = now ?? DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}';
}

Future<PrintJob> _finish(pw.Document doc, PdfInput input, String title, String fileBase, PdfPageFormat format, int count) async {
  final bytes = await doc.save();
  return PrintJob(
    title: title,
    fileName: '${fileBase}_${_stamp(input.now)}.pdf',
    bytes: bytes,
    format: format,
    pages: doc.document.pdfPageList.pages.length,
    count: count,
  );
}

/// 점선 테두리 상자.
pw.BoxDecoration _dashed(PdfColor c, double w, double r) => pw.BoxDecoration(
      border: pw.Border.all(color: c, width: w, style: pw.BorderStyle.dashed),
      borderRadius: pw.BorderRadius.circular(r),
    );

/// 체크 칸 (☐ 대신 도형).
pw.Widget _checkBox(double s) => pw.Container(
      width: s,
      height: s,
      decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.black, width: 0.8), borderRadius: pw.BorderRadius.circular(0.6)),
    );

pw.Widget _emptyNote(_Kit k, String msg) => pw.Padding(padding: const pw.EdgeInsets.all(8 * mm), child: k.text(msg, 12, color: _grey));

// ------------------------------------------------------------------ NFC 태그 안내 카드 (A4)

Future<PrintJob> buildTagCards(PdfInput input, {TagCardStyle style = TagCardStyle.card, String title = 'NFC 태그 안내 카드'}) async {
  final k = _Kit(input);
  final d = input.data;
  final cards = _list(d['cards']);
  final ssid = _s(d['wifi_ssid']);
  final wifiQr = d['wifi_qr'] as String?;
  final cols = style == TagCardStyle.large ? 1 : 2;
  final qrSize = 42 * mm;

  pw.Widget card(Map<String, Object?> c) {
    final treasure = _s(c['badge']).isNotEmpty;
    final kids = <pw.Widget>[
      if (treasure)
        pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 2 * mm, vertical: 0.3 * mm),
          decoration: pw.BoxDecoration(color: PdfColor.fromHex('#fff3c4'), borderRadius: pw.BorderRadius.circular(3 * mm)),
          child: k.text(c['badge'], 9, bold: true, color: PdfColor.fromHex('#7a5300')),
        ),
      pw.SizedBox(height: 12, child: k.text(k.eventName, 12, bold: true, color: _red, maxLines: 1)),
      pw.SizedBox(height: 2 * mm),
      k.text(c['title'], 18, bold: true, maxLines: 2),
      pw.SizedBox(height: 1.5 * mm),
      k.text(c['sub'], 10.5),
      pw.SizedBox(height: 2 * mm),
      if (c['kind'] == 'JOIN' && wifiQr != null) ...[
        pdfQr(wifiQr, qrSize),
        k.text('① Wi-Fi QR 먼저 찍기 → ② NFC 또는 아래 QR', 9.5, bold: true, color: _green),
        pw.SizedBox(height: 2 * mm),
      ],
      k.text('NFC', 14, bold: true, color: _green),
      if (c['qr'] is String) ...[pw.SizedBox(height: 2 * mm), pdfQr(c['qr'] as String, qrSize), pw.SizedBox(height: 2 * mm)],
      if (_s(c['qr_note']).isNotEmpty) k.text(c['qr_note'], 9, color: _grey),
      if (ssid.isNotEmpty) ...[pw.SizedBox(height: 1 * mm), k.text('먼저 학원 Wi-Fi「$ssid」에 연결하세요 (모바일 데이터 X)', 9.5, bold: true, color: _green)],
      pw.SizedBox(height: 1 * mm),
      k.text('태그 ${_s(c['code'])}${_s(c['location']).isNotEmpty ? ' · ${_s(c['location'])}' : ''}', 9, color: _grey),
      if (c['url'] is String) ...[pw.SizedBox(height: 1 * mm), k.text(c['url'], 7.5, color: _light)],
      pw.SizedBox(height: 1 * mm),
      k.hosts(logoH: 8 * mm),
      k.promo(height: 14 * mm, logoW: 36 * mm, logoH: 10 * mm, nameSize: 9, textSize: 8, topLine: true, itemMaxW: 45 * mm),
    ];
    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 5 * mm, vertical: 4.5 * mm),
      decoration: _dashed(treasure ? PdfColor.fromHex('#cc9900') : _red, 1.5, 3 * mm),
      child: pw.Column(mainAxisSize: pw.MainAxisSize.min, children: kids),
    );
  }

  final rows = <pw.Widget>[];
  for (var i = 0; i < cards.length; i += cols) {
    final chunk = cards.sublist(i, i + cols > cards.length ? cards.length : i + cols);
    rows.add(pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 6 * mm),
      child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        for (var j = 0; j < cols; j++) ...[
          if (j > 0) pw.SizedBox(width: 8 * mm),
          pw.Expanded(child: j < chunk.length ? card(chunk[j]) : pw.SizedBox()),
        ],
      ]),
    ));
  }
  final doc = _doc(input.assets, title);
  const format = PdfPageFormat.a4;
  doc.addPage(pw.MultiPage(
    pageFormat: format.copyWith(marginLeft: 10 * mm, marginRight: 10 * mm, marginTop: 9 * mm, marginBottom: 8 * mm),
    build: (_) => rows.isEmpty ? [_emptyNote(k, '인쇄할 활성 태그가 없습니다.')] : rows,
  ));
  final base = title.replaceAll(' ', '');
  return _finish(doc, input, title, base, format, cards.length);
}

// ------------------------------------------------------------------ 로그인 카드 (A4, 8명)

Future<PrintJob> buildLoginCards(PdfInput input) async {
  final k = _Kit(input);
  final d = input.data;
  final students = _list(d['students']);
  final perPage = (d['per_page'] as num?)?.toInt() ?? 8;
  final wifiQr = d['wifi_qr'] as String?;
  final ssid = _s(d['wifi_ssid']);
  final qrOff = d['login_qr_off'] == true;
  final qr = 26 * mm;

  pw.Widget pill(String s) => pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 1.5 * mm, vertical: 0.5 * mm),
        decoration: pw.BoxDecoration(color: PdfColor.fromHex('#eef8f0'), borderRadius: pw.BorderRadius.circular(2 * mm)),
        child: k.text(s, 8.5, bold: true),
      );

  pw.Widget qb(String data, String label, String small) => pw.Column(mainAxisSize: pw.MainAxisSize.min, children: [
        pdfQr(data, qr, quiet: 3),
        k.text(label, 8, bold: true),
        if (small.isNotEmpty) pw.SizedBox(width: 30 * mm, child: k.text(small, 6.5, color: _grey, maxLines: 1)),
      ]);

  pw.Widget card(Map<String, Object?> s) => pw.Container(
        padding: const pw.EdgeInsets.symmetric(horizontal: 3 * mm, vertical: 2.5 * mm),
        decoration: _dashed(_red, 1.1, 4 * mm),
        child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          pw.SizedBox(height: 9, child: k.text(k.eventName, 8, bold: true, color: _red, maxLines: 1)),
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            k.text(s['name'], 17, bold: true, maxLines: 1),
            pw.SizedBox(width: 3 * mm),
            pw.Padding(padding: const pw.EdgeInsets.only(bottom: 2), child: k.text(s['grade'], 11)),
          ]),
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Padding(padding: const pw.EdgeInsets.only(bottom: 1.5), child: k.text('비밀번호', 10)),
            pw.SizedBox(width: 1.5 * mm),
            k.text(s['pin'], 14, bold: true, letterSpacing: 2),
          ]),
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            if (wifiQr != null) ...[qb(wifiQr, '① Wi-Fi', ssid), pw.SizedBox(width: 6 * mm)],
            qb(_s(s['login_url']), '${wifiQr != null ? '② ' : ''}로그인', qrOff ? '(지금은 이름·비밀번호로 로그인)' : ''),
          ]),
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, children: [
            pill(wifiQr != null ? '1. Wi-Fi QR 찍기' : '학원 Wi-Fi 연결 후'),
            pw.SizedBox(width: 2 * mm),
            k.text('→', 8.5, bold: true),
            pw.SizedBox(width: 2 * mm),
            pill(wifiQr != null ? '2. 로그인 QR 찍기' : '로그인 QR 찍기'),
          ]),
          k.text('이 카드는 비밀번호와 같아요. 다른 사람에게 보여 주거나 빌려주지 마세요.', 6.5, color: _light, maxLines: 1),
          k.promo(height: 7 * mm, logoW: 24 * mm, logoH: 6 * mm, nameSize: 8, textSize: 7),
        ]),
      );

  final doc = _doc(input.assets, '로그인 카드');
  const format = PdfPageFormat.a4;
  final cellH = 69 * mm;
  if (students.isEmpty) {
    doc.addPage(pw.Page(pageFormat: format, build: (_) => _emptyNote(k, '인쇄할 학생이 없습니다.')));
  }
  for (var i = 0; i < students.length; i += perPage) {
    final chunk = students.sublist(i, i + perPage > students.length ? students.length : i + perPage);
    doc.addPage(pw.Page(
      pageFormat: format.copyWith(marginLeft: 7 * mm, marginRight: 7 * mm, marginTop: 7 * mm, marginBottom: 7 * mm),
      build: (_) => pw.Column(children: [
        for (var r = 0; r < (perPage + 1) ~/ 2; r++)
          pw.Padding(
            padding: pw.EdgeInsets.only(bottom: r < (perPage + 1) ~/ 2 - 1 ? 2 * mm : 0),
            child: pw.SizedBox(
              height: cellH,
              child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                pw.Expanded(child: r * 2 < chunk.length ? card(chunk[r * 2]) : pw.SizedBox()),
                pw.SizedBox(width: 2 * mm),
                pw.Expanded(child: r * 2 + 1 < chunk.length ? card(chunk[r * 2 + 1]) : pw.SizedBox()),
              ]),
            ),
          ),
      ]),
    ));
  }
  return _finish(doc, input, '로그인 카드', '로그인카드', format, students.length);
}

// ------------------------------------------------------------------ 입장 안내 포스터 (A4)

Future<PrintJob> buildEntrancePoster(PdfInput input) async {
  final k = _Kit(input);
  final d = input.data;
  final wifiQr = d['wifi_qr'] as String?;
  final signup = d['signup_on'] != false;
  final qr = 46 * mm;

  pw.Widget num(String n) => pw.Container(
        width: 13 * mm,
        height: 13 * mm,
        alignment: pw.Alignment.center,
        decoration: pw.BoxDecoration(color: _red2, shape: pw.BoxShape.circle),
        child: k.text(n, 20, bold: true, color: PdfColors.white),
      );

  pw.Widget pict(String s) => pw.Container(
        height: qr,
        width: qr,
        alignment: pw.Alignment.center,
        decoration: pw.BoxDecoration(color: PdfColor.fromHex('#f3f3f3'), borderRadius: pw.BorderRadius.circular(4 * mm)),
        child: k.text(s, 16, bold: true, color: _grey),
      );

  pw.Widget step(String n, List<pw.Widget> body) => pw.Expanded(
        child: pw.Container(
          padding: const pw.EdgeInsets.symmetric(horizontal: 3 * mm, vertical: 4 * mm),
          decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey300, width: 1.5), borderRadius: pw.BorderRadius.circular(4 * mm)),
          child: pw.Column(children: [num(n), pw.SizedBox(height: 2 * mm), ...body]),
        ),
      );

  final s1 = wifiQr != null
      ? [pdfQr(wifiQr, qr), pw.SizedBox(height: 2 * mm), k.text('카메라로 Wi-Fi QR 찍기', 14, bold: true), k.text('"네트워크 연결" 알림을 누르면 자동 연결', 10.5, color: _grey)]
      : [pict('Wi-Fi'), pw.SizedBox(height: 2 * mm), k.text('학원 Wi-Fi 연결', 14, bold: true)];
  final s2 = signup
      ? [pdfQr(_s(d['join_url']), qr), pw.SizedBox(height: 2 * mm), k.text('게임 시작 QR 찍기', 14, bold: true), k.text('또는 회원가입 NFC 카드에 휴대폰 뒷면 대기', 10.5, color: _grey)]
      : [pict('로그인 카드'), pw.SizedBox(height: 2 * mm), k.text('로그인 카드의 ② 로그인 QR 찍기', 14, bold: true), k.text('로그인 카드는 선생님께 받아요', 10.5, color: _grey)];
  final s3 = [
    pw.Container(
      width: 44 * mm,
      padding: const pw.EdgeInsets.symmetric(horizontal: 2 * mm, vertical: 3 * mm),
      decoration: pw.BoxDecoration(color: PdfColor.fromHex('#f7f7f7'), border: pw.Border.all(color: PdfColor.fromHex('#333333'), width: 2), borderRadius: pw.BorderRadius.circular(6 * mm)),
      child: pw.Container(
        padding: const pw.EdgeInsets.all(2 * mm),
        decoration: pw.BoxDecoration(color: PdfColors.white, border: pw.Border.all(color: PdfColors.grey400, width: 0.5), borderRadius: pw.BorderRadius.circular(2 * mm)),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          k.text('인터넷에 연결되어 있지 않음', 9, bold: true, align: pw.TextAlign.left),
          k.text('이 Wi-Fi 를 계속 사용할까요?', 9, align: pw.TextAlign.left),
          pw.SizedBox(height: 2 * mm),
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 3 * mm, vertical: 1 * mm),
            decoration: pw.BoxDecoration(color: PdfColor.fromHex('#1a7f37'), borderRadius: pw.BorderRadius.circular(2 * mm)),
            child: k.text('✓ 연결 유지', 9, bold: true, color: PdfColors.white),
          ),
        ]),
      ),
    ),
    pw.SizedBox(height: 3 * mm),
    k.text('"인터넷 없음" 알림이 나와도 연결 유지', 14, bold: true),
    k.text('학원 Wi-Fi 는 인터넷 없이 게임만 돼요. 정상이에요!', 10.5, color: _grey),
  ];
  final pw2 = _s(d['wifi_password']);
  final doc = _doc(input.assets, '입장 안내 포스터');
  const format = PdfPageFormat.a4;
  doc.addPage(pw.Page(
    pageFormat: format.copyWith(marginLeft: 10 * mm, marginRight: 10 * mm, marginTop: 10 * mm, marginBottom: 10 * mm),
    build: (_) => pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 8 * mm, vertical: 7 * mm),
      decoration: pw.BoxDecoration(border: pw.Border.all(color: _red2, width: 3), borderRadius: pw.BorderRadius.circular(12)),
      child: pw.Column(children: [
        k.text(k.eventName, 14, bold: true, color: _red2),
        pw.SizedBox(height: 1 * mm),
        k.text('이렇게 시작해요!', 26, bold: true),
        pw.SizedBox(height: 3 * mm),
        pw.Container(
          padding: const pw.EdgeInsets.all(3 * mm),
          decoration: pw.BoxDecoration(color: PdfColor.fromHex('#fff3cc'), borderRadius: pw.BorderRadius.circular(3 * mm)),
          child: k.text('모바일 데이터(LTE·5G)로는 미션 게임이 열리지 않아요. 꼭 학원 Wi-Fi 에 연결해 주세요.', 12.5, bold: true),
        ),
        pw.SizedBox(height: 5 * mm),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          step('1', s1),
          pw.SizedBox(width: 5 * mm),
          step('2', s2),
          pw.SizedBox(width: 5 * mm),
          step('3', s3),
        ]),
        pw.SizedBox(height: 5 * mm),
        k.text('Wi-Fi 이름: ${_s(d['wifi_ssid'])}', 16, bold: true),
        if (pw2.isNotEmpty) k.text('비밀번호: $pw2', 16, bold: true),
        pw.SizedBox(height: 3 * mm),
        pw.Align(
          alignment: pw.Alignment.centerLeft,
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            k.text('연결이 자꾸 끊기거나 게임이 안 열리면', 10.5, bold: true, align: pw.TextAlign.left),
            k.text('· 삼성: 설정 → 연결 → Wi-Fi → (점 3개 메뉴) 인텔리전트 Wi-Fi → "모바일 데이터로 전환" 끄기 (또는 잠시 모바일 데이터 끄기)', 10.5, align: pw.TextAlign.left, lineSpacing: 2),
            k.text('· 아이폰: 설정 → 셀룰러 → 맨 아래 "Wi-Fi 지원" 끄기 (또는 잠시 셀룰러 데이터 끄기)', 10.5, align: pw.TextAlign.left, lineSpacing: 2),
            k.text('· 그래도 안 되면 선생님께 말씀해 주세요!', 10.5, align: pw.TextAlign.left),
          ]),
        ),
        pw.Spacer(),
        k.promo(height: 16 * mm, logoW: 40 * mm, logoH: 12 * mm),
      ]),
    ),
  ));
  return _finish(doc, input, '입장 안내 포스터', '입장안내포스터', format, 1);
}

// ------------------------------------------------------------------ 시상 명단 (A4)

Future<PrintJob> buildAwardsList(PdfInput input) async {
  final k = _Kit(input);
  final d = input.data;
  final bands = _list(d['bands']);

  pw.Widget cell(Object? v, {bool right = false, bool bold = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 1 * mm, vertical: 1.2 * mm),
        child: k.text(v, 9, bold: bold, align: right ? pw.TextAlign.right : pw.TextAlign.left, maxLines: 1),
      );

  pw.Widget section(Map<String, Object?> b) {
    final ws = _list(b['winners']);
    final line = pw.TableBorder(horizontalInside: pw.BorderSide(color: PdfColor.fromHex('#e3e3e3'), width: 0.6), bottom: pw.BorderSide(color: PdfColor.fromHex('#e3e3e3'), width: 0.6));
    return pw.Container(
      padding: const pw.EdgeInsets.all(3 * mm),
      decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400, width: 0.6), borderRadius: pw.BorderRadius.circular(3 * mm)),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        k.text(b['name'], 12, bold: true, align: pw.TextAlign.left),
        pw.SizedBox(height: 2 * mm),
        if (ws.isEmpty)
          k.text('아직 기록이 없어요', 9, color: _light, align: pw.TextAlign.left)
        else ...[
          pw.Table(border: line, columnWidths: const {
            0: pw.FlexColumnWidth(1.1), 1: pw.FlexColumnWidth(2.2), 2: pw.FlexColumnWidth(1.1),
            3: pw.FlexColumnWidth(1.6), 4: pw.FlexColumnWidth(0.9), 5: pw.FlexColumnWidth(1.6),
          }, children: [
            pw.TableRow(children: [cell('순위', bold: true), cell('이름', bold: true), cell('학년', bold: true), cell('랭킹 점수', bold: true), cell('별', bold: true), cell('완료 미션', bold: true)]),
            for (final r in ws)
              pw.TableRow(children: [
                cell('${_s(r['rank'])}위', bold: true), cell(r['name']), cell(r['grade']),
                cell(r['coins'], right: true), cell(r['stars'], right: true), cell(r['done'], right: true),
              ]),
          ]),
          if (b['ties'] == true) pw.Padding(padding: const pw.EdgeInsets.only(top: 1 * mm), child: k.text('※ 같은 점수는 같은 순위(동점자 포함)', 7.5, color: _grey, align: pw.TextAlign.left)),
        ],
      ]),
    );
  }

  final rows = <pw.Widget>[];
  for (var i = 0; i < bands.length; i += 2) {
    rows.add(pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 4 * mm),
      child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Expanded(child: section(bands[i])),
        pw.SizedBox(width: 4 * mm),
        pw.Expanded(child: i + 1 < bands.length ? section(bands[i + 1]) : pw.SizedBox()),
      ]),
    ));
  }
  final doc = _doc(input.assets, '시상 명단');
  const format = PdfPageFormat.a4;
  doc.addPage(pw.MultiPage(
    pageFormat: format.copyWith(marginLeft: 14 * mm, marginRight: 14 * mm, marginTop: 14 * mm, marginBottom: 12 * mm),
    build: (_) => [
      k.text('${k.eventName.isEmpty ? '' : '${k.eventName} '}시상 명단', 16.5, bold: true),
      pw.SizedBox(height: 1 * mm),
      k.text('학년대별 1~3위 · 확정 ${_s(d['at'])}', 9, color: _grey),
      if (d['live'] == true) ...[pw.SizedBox(height: 1 * mm), k.text('※ 최종 순위가 아직 확정되지 않아 지금 기록으로 만든 명단입니다.', 9.5, bold: true, color: PdfColor.fromHex('#bb0000'))],
      pw.SizedBox(height: 4 * mm),
      ...rows,
      pw.SizedBox(height: 2 * mm),
      k.hosts(),
      k.promo(height: 14 * mm, logoW: 30 * mm, logoH: 12 * mm, nameSize: 8.5, textSize: 8.5),
    ],
  ));
  return _finish(doc, input, '시상 명단', '시상명단', format, bands.length);
}

// ------------------------------------------------------------------ 미션 완주 인증서 (A5, 1명 1장)

Future<PrintJob> buildCertificates(PdfInput input) async {
  final k = _Kit(input);
  final d = input.data;
  final rows = _list(d['rows']);
  final total = d['total_missions'];
  final doc = _doc(input.assets, '미션 완주 인증서');
  const format = PdfPageFormat.a5;
  final certRed = PdfColor.fromHex('#c0392b');

  pw.Widget numBox(String big, String label) => pw.Column(children: [k.text(big, 19.5, bold: true), k.text(label, 9, color: _grey)]);

  for (final r in rows) {
    doc.addPage(pw.Page(
      pageFormat: format.copyWith(marginLeft: 8 * mm, marginRight: 8 * mm, marginTop: 8 * mm, marginBottom: 8 * mm),
      build: (_) => pw.Container(
        // 이중선 테두리 (HTML border:3mm double)
        decoration: pw.BoxDecoration(border: pw.Border.all(color: certRed, width: 1 * mm), borderRadius: pw.BorderRadius.circular(4 * mm)),
        padding: const pw.EdgeInsets.all(1 * mm),
        child: pw.Container(
          decoration: pw.BoxDecoration(border: pw.Border.all(color: certRed, width: 0.8 * mm), borderRadius: pw.BorderRadius.circular(3 * mm)),
          padding: const pw.EdgeInsets.symmetric(horizontal: 8 * mm, vertical: 9 * mm),
          child: pw.Column(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            k.text(k.eventName, 10.5, bold: true, color: PdfColor.fromHex('#2e7d32')),
            k.text(d['title'], 22.5, bold: true, color: certRed),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              k.text(r['name'], 19.5, bold: true),
              pw.SizedBox(width: 2 * mm),
              pw.Padding(padding: const pw.EdgeInsets.only(bottom: 2), child: k.text('(${_s(r['grade'])})', 12, color: _grey)),
            ]),
            pw.Padding(padding: const pw.EdgeInsets.symmetric(horizontal: 4 * mm), child: k.text(d['text'], 10.5, lineSpacing: 5)),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.center, children: [
              numBox(_s(r['done']), '완료 미션${total != null ? ' / ${_s(total)}' : ''}'),
              pw.SizedBox(width: 12 * mm),
              numBox('★ ${_s(r['stars'])}', '받은 별'),
            ]),
            k.text(d['date'], 10.5),
            pw.Column(children: [
              k.hosts(size: 9, logoW: 25 * mm, logoH: 10 * mm),
              pw.SizedBox(height: 2 * mm),
              k.promo(height: 13 * mm, logoW: 30 * mm, logoH: 12 * mm, nameSize: 8.5, textSize: 8.5),
            ]),
          ]),
        ),
      ),
    ));
  }
  if (rows.isEmpty) doc.addPage(pw.Page(pageFormat: format, build: (_) => _emptyNote(k, '인쇄할 학생이 없습니다.')));
  return _finish(doc, input, '미션 완주 인증서', '인증서', format, rows.length);
}

// ------------------------------------------------------------------ 태그 기록 순서표 + 번호 스티커 (A4)

pw.Widget _stickerPage(_Kit k, List<Map<String, Object?>> rows) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      k.text('번호 스티커', 16, bold: true, align: pw.TextAlign.left),
      pw.SizedBox(height: 1 * mm),
      k.text('잘라서 태그 뒷면이나 봉투에 붙이세요(태그 구분용).', 9, color: _grey, align: pw.TextAlign.left),
      pw.SizedBox(height: 3 * mm),
    ]);

List<pw.Widget> _stickerRows(_Kit k, List<Map<String, Object?>> rows) {
  final out = <pw.Widget>[];
  for (var i = 0; i < rows.length; i += 5) {
    out.add(pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 3 * mm),
      child: pw.Row(children: [
        for (var j = 0; j < 5; j++) ...[
          if (j > 0) pw.SizedBox(width: 3 * mm),
          pw.Expanded(
            child: i + j < rows.length
                ? pw.Container(
                    height: 14 * mm,
                    alignment: pw.Alignment.center,
                    decoration: _dashed(PdfColor.fromHex('#888888'), 0.8, 2 * mm),
                    child: k.text(rows[i + j]['code'], 14, bold: true, letterSpacing: 0.5, maxLines: 1),
                  )
                : pw.SizedBox(height: 14 * mm),
          ),
        ],
      ]),
    ));
  }
  return out;
}

Future<PrintJob> buildTagOrderSheet(PdfInput input, {bool withStickers = true}) async {
  final k = _Kit(input);
  final rows = _list(input.data['rows']);
  final doc = _doc(input.assets, '태그 기록 순서표');
  const format = PdfPageFormat.a4;
  final page = format.copyWith(marginLeft: 10 * mm, marginRight: 10 * mm, marginTop: 10 * mm, marginBottom: 10 * mm);
  pw.Widget c(pw.Widget w, {pw.Alignment al = pw.Alignment.centerLeft}) =>
      pw.Container(padding: const pw.EdgeInsets.all(1.5 * mm), alignment: al, child: w);
  final head = pw.TableRow(
    decoration: const pw.BoxDecoration(color: PdfColors.grey200),
    repeat: true,
    children: [
      for (final h in ['순번', '확인', '코드 · 이름', 'QR', '기록할 URL', '설치 장소']) c(k.text(h, 9, bold: true), al: pw.Alignment.center),
    ],
  );
  final body = [
    for (final t in rows)
      pw.TableRow(verticalAlignment: pw.TableCellVerticalAlignment.middle, children: [
        c(k.text(t['n'], 9), al: pw.Alignment.center),
        c(pw.Column(children: [_checkBox(4.5 * mm), if (_s(t['state']).isNotEmpty) k.text(t['state'], 6.5, color: _light)]), al: pw.Alignment.center),
        c(pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          k.text(t['code'], 13, bold: true, align: pw.TextAlign.left),
          k.text(t['desc'], 8, color: _grey, align: pw.TextAlign.left),
        ])),
        c(pdfQr(_s(t['url']), 18 * mm, quiet: 2), al: pw.Alignment.center),
        c(k.text(t['url'], 7, align: pw.TextAlign.left)),
        c(pw.SizedBox(height: 12 * mm, child: k.text(t['location'], 8.5, align: pw.TextAlign.left))),
      ]),
  ];
  doc.addPage(pw.MultiPage(
    pageFormat: page,
    build: (_) => [
      k.text('태그 기록 순서표', 16, bold: true, align: pw.TextAlign.left),
      pw.SizedBox(height: 1 * mm),
      k.text('순서대로 [복사 → NFC Tools 에서 쓰기 → 태그를 다시 찍어 확인] 후 확인 칸에 표시하고 설치 장소를 적으세요. '
          "휴대폰 등록 도우미에서 '확인됨'이 되어야 끝입니다.", 9, color: _grey, align: pw.TextAlign.left),
      k.text('작업용 표입니다(학생에게 나눠 주지 마세요). 서버 주소: ${_s(input.data['base_url'])}', 8, color: _light, align: pw.TextAlign.left),
      pw.SizedBox(height: 3 * mm),
      pw.Table(
        border: pw.TableBorder.all(color: PdfColor.fromHex('#999999'), width: 0.6),
        columnWidths: {0: const pw.FixedColumnWidth(10 * mm), 1: const pw.FixedColumnWidth(14 * mm), 2: const pw.FlexColumnWidth(1),
          3: const pw.FixedColumnWidth(21 * mm), 4: const pw.FixedColumnWidth(50 * mm), 5: const pw.FixedColumnWidth(38 * mm)},
        children: [head, if (body.isEmpty) pw.TableRow(children: [c(k.text('기록할 활성 태그가 없습니다.', 9)), for (var i = 0; i < 5; i++) pw.SizedBox()]) else ...body],
      ),
    ],
  ));
  if (withStickers && rows.isNotEmpty) {
    doc.addPage(pw.MultiPage(pageFormat: page, build: (_) => [_stickerPage(k, rows), ..._stickerRows(k, rows)]));
  }
  return _finish(doc, input, '태그 기록 순서표', '태그기록순서표', format, rows.length);
}

Future<PrintJob> buildNumberStickers(PdfInput input) async {
  final k = _Kit(input);
  final rows = _list(input.data['rows']);
  final doc = _doc(input.assets, '번호 스티커');
  const format = PdfPageFormat.a4;
  doc.addPage(pw.MultiPage(
    pageFormat: format.copyWith(marginLeft: 10 * mm, marginRight: 10 * mm, marginTop: 10 * mm, marginBottom: 10 * mm),
    build: (_) => [_stickerPage(k, rows), if (rows.isEmpty) _emptyNote(k, '기록할 활성 태그가 없습니다.'), ..._stickerRows(k, rows)],
  ));
  return _finish(doc, input, '번호 스티커', '번호스티커', format, rows.length);
}

// ------------------------------------------------------------------ 미수령 선물 목록 (A4)

Future<PrintJob> buildUnpickedList(PdfInput input) async {
  final k = _Kit(input);
  final rows = _list(input.data['rows']);
  final doc = _doc(input.assets, '미수령 선물 목록');
  const format = PdfPageFormat.a4;
  pw.Widget c(Object? v, {bool right = false, bool bold = false, double size = 10.5, double? ls}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 2.5 * mm, vertical: 2 * mm),
        child: k.text(v, size, bold: bold, align: right ? pw.TextAlign.right : pw.TextAlign.left, letterSpacing: ls),
      );
  doc.addPage(pw.MultiPage(
    pageFormat: format.copyWith(marginLeft: 12 * mm, marginRight: 12 * mm, marginTop: 12 * mm, marginBottom: 12 * mm),
    build: (_) => [
      k.text('미수령 선물 목록 (${rows.length}건)', 16, bold: true, align: pw.TextAlign.left),
      pw.SizedBox(height: 1 * mm),
      k.text('학생 이름순 · 출력 시각 ${_s(input.data['printed_at'])} · 수령 처리 시 추가 코인 차감 없음', 10, color: _grey, align: pw.TextAlign.left),
      pw.SizedBox(height: 4 * mm),
      pw.Table(
        border: pw.TableBorder.all(color: PdfColor.fromHex('#888888'), width: 0.6),
        columnWidths: {0: const pw.FixedColumnWidth(10 * mm), 1: const pw.FlexColumnWidth(2), 2: const pw.FlexColumnWidth(1),
          3: const pw.FlexColumnWidth(3), 4: const pw.FixedColumnWidth(14 * mm), 5: const pw.FixedColumnWidth(26 * mm), 6: const pw.FixedColumnWidth(16 * mm)},
        children: [
          pw.TableRow(decoration: const pw.BoxDecoration(color: PdfColors.grey200), repeat: true, children: [
            for (final h in ['#', '학생', '학년', '선물', '수량', '수령 번호', '확인']) c(h, bold: true),
          ]),
          if (rows.isEmpty)
            pw.TableRow(children: [c(''), c('미수령 선물이 없습니다.'), for (var i = 0; i < 5; i++) c('')])
          else
            for (var i = 0; i < rows.length; i++)
              pw.TableRow(children: [
                c(i + 1), c(rows[i]['student']), c(rows[i]['grade']), c(rows[i]['product']),
                c(rows[i]['qty'], right: true), c(rows[i]['code'], bold: true, size: 12, ls: 1), c(''),
              ]),
        ],
      ),
    ],
  ));
  return _finish(doc, input, '미수령 선물 목록', '미수령선물목록', format, rows.length);
}
