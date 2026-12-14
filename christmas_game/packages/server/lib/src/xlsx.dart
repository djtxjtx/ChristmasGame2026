/// 아주 작은 .xlsx(OOXML) 쓰기 도구 (Python openpyxl 대신). 여러 모듈이 같이 쓴다(rank_groups, final_results).
/// 문자열은 inlineStr, 숫자는 숫자 셀, 첫 줄 굵게(선택), 첫 줄 고정(freeze A2), 열 너비만 지원한다.
/// - [xlsxBytes]: 시트 1개 (머리글 + 행)
/// - [buildXlsx]: 시트 여러 개
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cg_core/cg_core.dart';

class XlsxSheet {
  final String title;

  /// 행 목록. null 칸은 비워 둔다.
  final List<List<Object?>> rows;

  /// 첫 줄에서 굵게 표시할 칸 수(머리글).
  final int boldHeader;
  final List<num> widths;
  final bool freezeHeader;
  XlsxSheet(this.title, this.rows, {this.boldHeader = 0, this.widths = const [], this.freezeHeader = true});
}

String colLetter(int i) {
  var n = i + 1;
  var s = '';
  while (n > 0) {
    final m = (n - 1) % 26;
    s = String.fromCharCode(65 + m) + s;
    n = (n - 1) ~/ 26;
  }
  return s;
}

/// XML 1.0 에 쓸 수 없는 글자를 빼고 이스케이프.
String _x(String s) {
  final sb = StringBuffer();
  for (final r in s.runes) {
    if (r < 0x20 && r != 0x09 && r != 0x0A && r != 0x0D) continue;
    if (r == 0xFFFE || r == 0xFFFF) continue;
    switch (r) {
      case 0x26:
        sb.write('&amp;');
      case 0x3C:
        sb.write('&lt;');
      case 0x3E:
        sb.write('&gt;');
      case 0x22:
        sb.write('&quot;');
      default:
        sb.writeCharCode(r);
    }
  }
  return sb.toString();
}

const _xmlHead = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n';
const _nsMain = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const _nsRel = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _nsPkgRel = 'http://schemas.openxmlformats.org/package/2006/relationships';

String _cell(String ref, Object? v, bool bold) {
  final s = bold ? ' s="1"' : '';
  if (v is bool) return '<c r="$ref" t="b"$s><v>${v ? 1 : 0}</v></c>';
  if (v is int) return '<c r="$ref"$s><v>$v</v></c>';
  if (v is double) {
    if (v.isNaN || v.isInfinite) return '<c r="$ref" t="inlineStr"$s><is><t>${pyFloatRepr(v)}</t></is></c>';
    return '<c r="$ref"$s><v>${pyFloatRepr(v)}</v></c>';
  }
  final text = _x(pyStr(v));
  final sp = text != text.trim() ? ' xml:space="preserve"' : '';
  return '<c r="$ref" t="inlineStr"$s><is><t$sp>$text</t></is></c>';
}

String _sheetXml(XlsxSheet sh) {
  final sb = StringBuffer('$_xmlHead<worksheet xmlns="$_nsMain" xmlns:r="$_nsRel">');
  sb.write('<sheetViews><sheetView workbookViewId="0">');
  if (sh.freezeHeader) sb.write('<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>');
  sb.write('</sheetView></sheetViews><sheetFormatPr defaultRowHeight="15"/>');
  if (sh.widths.isNotEmpty) {
    sb.write('<cols>');
    for (var i = 0; i < sh.widths.length; i++) {
      sb.write('<col min="${i + 1}" max="${i + 1}" width="${sh.widths[i]}" customWidth="1"/>');
    }
    sb.write('</cols>');
  }
  sb.write('<sheetData>');
  for (var r = 0; r < sh.rows.length; r++) {
    final row = sh.rows[r];
    sb.write('<row r="${r + 1}">');
    for (var c = 0; c < row.length; c++) {
      if (row[c] == null) continue;
      sb.write(_cell('${colLetter(c)}${r + 1}', row[c], r == 0 && c < sh.boldHeader));
    }
    sb.write('</row>');
  }
  sb.write('</sheetData></worksheet>');
  return sb.toString();
}

const _styles = '$_xmlHead<styleSheet xmlns="$_nsMain">'
    '<fonts count="2"><font><sz val="11"/><name val="Calibri"/><family val="2"/></font>'
    '<font><b/><sz val="11"/><name val="Calibri"/><family val="2"/></font></fonts>'
    '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
    '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
    '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
    '<cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
    '<xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs>'
    '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
    '</styleSheet>';

/// 시트 목록 → .xlsx 바이트.
Uint8List buildXlsx(List<XlsxSheet> sheets) {
  final n = sheets.length;
  final ct = StringBuffer('$_xmlHead<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>');
  for (var i = 1; i <= n; i++) {
    ct.write('<Override PartName="/xl/worksheets/sheet$i.xml" '
        'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
  }
  ct.write('</Types>');
  const rels = '$_xmlHead<Relationships xmlns="$_nsPkgRel">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>';
  final wb = StringBuffer('$_xmlHead<workbook xmlns="$_nsMain" xmlns:r="$_nsRel"><bookViews><workbookView activeTab="0"/></bookViews><sheets>');
  final wbRels = StringBuffer('$_xmlHead<Relationships xmlns="$_nsPkgRel">');
  for (var i = 1; i <= n; i++) {
    wb.write('<sheet name="${_x(sheets[i - 1].title)}" sheetId="$i" r:id="rId$i"/>');
    wbRels.write('<Relationship Id="rId$i" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" '
        'Target="worksheets/sheet$i.xml"/>');
  }
  wb.write('</sheets></workbook>');
  wbRels.write('<Relationship Id="rId${n + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" '
      'Target="styles.xml"/></Relationships>');

  final arc = Archive();
  void add(String name, String text) => arc.addFile(ArchiveFile.bytes(name, utf8.encode(text)));
  add('[Content_Types].xml', ct.toString());
  add('_rels/.rels', rels);
  add('xl/workbook.xml', wb.toString());
  add('xl/_rels/workbook.xml.rels', wbRels.toString());
  add('xl/styles.xml', _styles);
  for (var i = 1; i <= n; i++) {
    add('xl/worksheets/sheet$i.xml', _sheetXml(sheets[i - 1]));
  }
  return ZipEncoder().encodeBytes(arc);
}

/// 시트 1개짜리 통합 문서: 첫 줄 [header](굵게) + [rows].
Uint8List xlsxBytes(String title, List<Object?> header, List<List<Object?>> rows,
        {List<num> widths = const [], bool freezeHeader = true}) =>
    buildXlsx([
      XlsxSheet(title, [List<Object?>.of(header), ...rows], boldHeader: header.length, widths: widths, freezeHeader: freezeHeader),
    ]);
