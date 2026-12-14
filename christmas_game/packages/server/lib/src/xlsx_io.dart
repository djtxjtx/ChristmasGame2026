/// .xlsx 읽기 + 서식 있는 쓰기 (Python openpyxl 대신, roster.py 용).
///
/// - [readFirstSheet]: 첫 번째 시트의 값(공유 문자열·inlineStr·숫자·참/거짓). Excel·LibreOffice·openpyxl 파일 정도면 충분.
/// - [styledXlsxBytes]: 시트 1개, 머리글 굵게 + 배경색, 열 너비, 텍스트 서식(@) 열(0으로 시작하는 번호 유지).
/// 간단한 내보내기(서식 없음)는 xlsx.dart 의 xlsxBytes 를 쓴다.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

String _colLetter(int i) {
  var n = i + 1;
  var s = '';
  while (n > 0) {
    final r = (n - 1) % 26;
    s = String.fromCharCode(65 + r) + s;
    n = (n - 1) ~/ 26;
  }
  return s;
}

int _colIndex(String letters) {
  var n = 0;
  for (final cu in letters.codeUnits) {
    n = n * 26 + (cu - 64);
  }
  return n - 1;
}

final _illegal = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F￾￿]');

String _xml(String s) => s
    .replaceAll(_illegal, '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

String _num(num v) {
  if (v is int) return '$v';
  if (v.isFinite && v == v.truncateToDouble() && v.abs() < 1e15) return '${v.toInt()}';
  return '$v';
}

/// 시트 1개짜리 xlsx. 첫 줄은 굵게(+ [headerFill] RRGGBB 배경). [textCols] 열은 1행부터
/// max(행 수, [textRows]) 행까지 텍스트 서식(@).
Uint8List styledXlsxBytes(
  String title,
  List<Object?> headers,
  List<List<Object?>> rows, {
  String? headerFill,
  List<num> widths = const [],
  List<int> textCols = const [],
  int textRows = 0,
}) {
  final xfs = <String, int>{'0|0|0': 0};
  int style(bool bold, bool fill, bool text) {
    final k = '${bold ? 1 : 0}|${fill ? 1 : 0}|${text ? 1 : 0}';
    return xfs.putIfAbsent(k, () => xfs.length);
  }

  final all = <List<Object?>>[headers, ...rows];
  final nRows = textCols.isEmpty ? all.length : (all.length > textRows ? all.length : textRows);
  final maxText = textCols.isEmpty ? 0 : textCols.reduce((a, b) => a > b ? a : b) + 1;
  final sb = StringBuffer();
  for (var r = 0; r < nRows; r++) {
    final row = r < all.length ? all[r] : const <Object?>[];
    final width = row.length > maxText ? row.length : maxText;
    final cells = StringBuffer();
    for (var c = 0; c < width; c++) {
      final v = c < row.length ? row[c] : null;
      final s = style(r == 0, r == 0 && headerFill != null, textCols.contains(c));
      final ref = '${_colLetter(c)}${r + 1}';
      final sAttr = s == 0 ? '' : ' s="$s"';
      if (v == null || (v is String && v.isEmpty)) {
        if (s != 0) cells.write('<c r="$ref"$sAttr/>');
      } else if (v is bool) {
        cells.write('<c r="$ref"$sAttr t="b"><v>${v ? 1 : 0}</v></c>');
      } else if (v is num) {
        cells.write('<c r="$ref"$sAttr><v>${_num(v)}</v></c>');
      } else {
        final t = v.toString();
        final sp = t.trim() != t ? ' xml:space="preserve"' : '';
        cells.write('<c r="$ref"$sAttr t="inlineStr"><is><t$sp>${_xml(t)}</t></is></c>');
      }
    }
    sb.write('<row r="${r + 1}">$cells</row>');
  }
  final maxCol = all.fold<int>(maxText, (m, r) => r.length > m ? r.length : m);
  final dim = 'A1:${_colLetter((maxCol > 0 ? maxCol : 1) - 1)}${nRows > 0 ? nRows : 1}';
  final cols = widths.isEmpty
      ? ''
      : '<cols>${[for (var i = 0; i < widths.length; i++) '<col min="${i + 1}" max="${i + 1}" width="${widths[i]}" customWidth="1"/>'].join()}</cols>';
  final sheet = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<dimension ref="$dim"/><sheetViews><sheetView workbookViewId="0"/></sheetViews>'
      '<sheetFormatPr defaultRowHeight="15"/>$cols<sheetData>$sb</sheetData>'
      '<pageMargins left="0.75" right="0.75" top="1" bottom="1" header="0.5" footer="0.5"/></worksheet>';
  final xfList = (xfs.entries.toList()..sort((a, b) => a.value.compareTo(b.value))).map((e) {
    final p = e.key.split('|');
    final bold = p[0] == '1', fill = p[1] == '1', text = p[2] == '1';
    final a = StringBuffer('numFmtId="${text ? 49 : 0}" fontId="${bold ? 1 : 0}" fillId="${fill ? 2 : 0}" borderId="0" xfId="0"');
    if (text) a.write(' applyNumberFormat="1"');
    if (bold) a.write(' applyFont="1"');
    if (fill) a.write(' applyFill="1"');
    return '<xf $a/>';
  }).join();
  final fc = headerFill ?? 'FFFFFF';
  final styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
      '<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
      '<fonts count="2"><font><sz val="11"/><name val="Calibri"/><family val="2"/></font>'
      '<font><b/><sz val="11"/><name val="Calibri"/><family val="2"/></font></fonts>'
      '<fills count="3"><fill><patternFill/></fill><fill><patternFill patternType="gray125"/></fill>'
      '<fill><patternFill patternType="solid"><fgColor rgb="00$fc"/><bgColor rgb="00$fc"/></patternFill></fill></fills>'
      '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
      '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
      '<cellXfs count="${xfs.length}">$xfList</cellXfs>'
      '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>';
  final workbook = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<bookViews><workbookView activeTab="0"/></bookViews>'
      '<sheets><sheet name="${_xml(title)}" sheetId="1" r:id="rId1"/></sheets></workbook>';
  const wbRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '</Relationships>';
  const rootRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>';
  const contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      '</Types>';
  final arc = Archive();
  void add(String name, String text) => arc.addFile(ArchiveFile.bytes(name, utf8.encode(text)));
  add('[Content_Types].xml', contentTypes);
  add('_rels/.rels', rootRels);
  add('xl/workbook.xml', workbook);
  add('xl/_rels/workbook.xml.rels', wbRels);
  add('xl/styles.xml', styles);
  add('xl/worksheets/sheet1.xml', sheet);
  return Uint8List.fromList(ZipEncoder().encodeBytes(arc));
}

// ---------------------------------------------------------------- 읽기

String _unxml(String s) => s.replaceAllMapped(RegExp(r'&(#x[0-9A-Fa-f]+|#[0-9]+|amp|lt|gt|quot|apos);'), (m) {
      final e = m.group(1)!;
      switch (e) {
        case 'amp':
          return '&';
        case 'lt':
          return '<';
        case 'gt':
          return '>';
        case 'quot':
          return '"';
        case 'apos':
          return "'";
      }
      return String.fromCharCode(e.startsWith('#x') ? int.parse(e.substring(2), radix: 16) : int.parse(e.substring(1)));
    });

/// `<t>` 조각을 모두 이어 붙인 글 (서식 있는 글 `<r><t>` 포함, 발음 `<rPh>` 제외).
String _texts(String xml) {
  final noPh = xml.replaceAll(RegExp(r'<rPh\b[\s\S]*?</rPh>'), '');
  final sb = StringBuffer();
  for (final m in RegExp(r'<t(?:\s[^>]*)?>([\s\S]*?)</t>').allMatches(noPh)) {
    sb.write(_unxml(m.group(1)!));
  }
  return sb.toString();
}

String? _attr(String tag, String name) => RegExp('(?:^|\\s)$name="([^"]*)"').firstMatch(tag)?.group(1);

/// 첫 번째 시트의 행 목록 (openpyxl iter_rows(values_only=True) 처럼 같은 너비). 값: String/int/double/bool/null.
/// 읽을 수 없으면 [FormatException].
List<List<Object?>> readFirstSheet(List<int> data) {
  final Archive arc;
  try {
    arc = ZipDecoder().decodeBytes(data);
  } catch (e) {
    throw FormatException('not a zip: $e');
  }
  String? file(String name) {
    final f = arc.findFile(name);
    return f == null ? null : utf8.decode(f.content, allowMalformed: true);
  }

  final wb = file('xl/workbook.xml');
  if (wb == null) throw const FormatException('no workbook');
  var sheetPath = 'xl/worksheets/sheet1.xml';
  final firstSheet = RegExp(r'<(?:\w+:)?sheet\s[^>]*>').firstMatch(wb)?.group(0);
  final relId = firstSheet == null ? null : RegExp(r'\b\w+:id="([^"]*)"').firstMatch(firstSheet)?.group(1);
  final rels = file('xl/_rels/workbook.xml.rels');
  if (relId != null && rels != null) {
    for (final m in RegExp(r'<Relationship\s[^>]*>').allMatches(rels)) {
      final tag = m.group(0)!;
      if (_attr(tag, 'Id') == relId) {
        final t = _attr(tag, 'Target') ?? '';
        sheetPath = t.startsWith('/') ? t.substring(1) : 'xl/$t';
      }
    }
  }
  final sheet = file(sheetPath);
  if (sheet == null) throw const FormatException('no sheet');
  final shared = <String>[];
  final ss = file('xl/sharedStrings.xml');
  if (ss != null) {
    for (final m in RegExp(r'<si>([\s\S]*?)</si>|<si/>').allMatches(ss)) {
      shared.add(_texts(m.group(1) ?? ''));
    }
  }
  final out = <List<Object?>>[];
  final rowRe = RegExp(r'<row\b([^>]*?)(?:/>|>([\s\S]*?)</row>)');
  final cellRe = RegExp(r'<c\b([^>]*?)(?:/>|>([\s\S]*?)</c>)');
  for (final rm in rowRe.allMatches(sheet)) {
    final rAttr = _attr(rm.group(1)!, 'r');
    final rowIdx = rAttr != null ? int.parse(rAttr) - 1 : out.length;
    while (out.length < rowIdx) {
      out.add(<Object?>[]);
    }
    final row = <Object?>[];
    for (final cm in cellRe.allMatches(rm.group(2) ?? '')) {
      final attrs = cm.group(1)!;
      final body = cm.group(2) ?? '';
      final ref = _attr(attrs, 'r');
      final col = ref != null ? _colIndex(RegExp(r'^[A-Z]+').firstMatch(ref)!.group(0)!) : row.length;
      final t = _attr(attrs, 't') ?? 'n';
      final vm = RegExp(r'<v>([\s\S]*?)</v>').firstMatch(body);
      final v = vm == null ? null : _unxml(vm.group(1)!);
      Object? val;
      switch (t) {
        case 's':
          val = v == null ? null : shared[int.parse(v.trim())];
        case 'inlineStr':
          val = _texts(body);
        case 'str':
        case 'e':
          val = v;
        case 'b':
          val = v == null ? null : v.trim() == '1';
        default:
          final s = v?.trim() ?? '';
          val = s.isEmpty ? null : (RegExp(r'^-?\d+$').hasMatch(s) ? int.parse(s) : double.parse(s));
      }
      while (row.length < col) {
        row.add(null);
      }
      if (row.length == col) {
        row.add(val);
      } else {
        row[col] = val;
      }
    }
    out.add(row);
  }
  final w = out.fold<int>(0, (m, r) => r.length > m ? r.length : m);
  for (final r in out) {
    while (r.length < w) {
      r.add(null);
    }
  }
  return out;
}
