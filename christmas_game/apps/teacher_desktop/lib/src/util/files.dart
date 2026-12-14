/// 파일 저장·인쇄 페이지·브라우저 열기 도우미.
///
/// - [saveDownload]: 관리자 세션으로 파일(엑셀·zip·CSV)을 받아 **저장 창**에서 고른 곳에 쓴다(legacy `<a href download>`).
/// - [openPrintPage]: 인쇄용 HTML(/admin/print/*)은 관리자 세션이 필요해 브라우저로 바로 열 수 없다.
///   앱이 받아 `<base href="http://localhost:포트/">` 를 넣어 데이터 폴더 `export/print_*.html` 에 저장한 뒤 기본 브라우저로 연다
///   (그림은 서버 주소에서 그대로 불러온다). 브라우저의 인쇄(Ctrl+P)로 인쇄한다.
/// - [openInBrowser]: 공개 페이지(/board, /net-test)는 기본 브라우저로 연다.
library;

import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../api/api_client.dart';
import '../widgets/toast.dart';

/// 저장한 경로 또는 null(취소·실패).
Future<String?> saveDownload(ApiClient api, String path, {required String suggestedName, List<XTypeGroup> types = const []}) async {
  final loc = await getSaveLocation(suggestedName: suggestedName, acceptedTypeGroups: types);
  if (loc == null) return null;
  final d = await api.download(path);
  if (!d.ok) {
    showToast('파일을 받지 못했습니다 (${d.status}).', error: true);
    return null;
  }
  await File(loc.path).writeAsBytes(d.bytes, flush: true);
  showToast('저장했습니다: ${loc.path}');
  return loc.path;
}

/// 인쇄용 HTML 을 받아 브라우저로 연다. [dataDir] 의 export/ 에 저장. 성공하면 파일 경로.
Future<String?> openPrintPage(ApiClient api, String path, {required String dataDir, required String name}) async {
  final d = await api.download(path);
  if (!d.ok) {
    showToast('인쇄 페이지를 열지 못했습니다 (${d.status}).', error: true);
    return null;
  }
  var html = utf8.decode(d.bytes, allowMalformed: true);
  final base = '<base href="${api.baseUrl.replaceFirst('127.0.0.1', 'localhost')}/">';
  final i = html.toLowerCase().indexOf('<head>');
  html = i >= 0 ? '${html.substring(0, i + 6)}$base${html.substring(i + 6)}' : '$base$html';
  final dir = Directory(p.join(dataDir, 'export'))..createSync(recursive: true);
  final f = File(p.join(dir.path, 'print_$name.html'));
  await f.writeAsString(html, flush: true);
  await launchUrl(Uri.file(f.path));
  return f.path;
}

Future<void> openInBrowser(String url) async {
  if (!await launchUrl(Uri.parse(url))) showToast('브라우저를 열 수 없습니다: $url', error: true);
}

Future<void> openFolder(String path) async {
  if (!await launchUrl(Uri.directory(path))) showToast('폴더를 열 수 없습니다: $path', error: true);
}

const xlsxType = XTypeGroup(label: 'Excel', extensions: ['xlsx'], uniformTypeIdentifiers: ['org.openxmlformats.spreadsheetml.sheet']);
const zipType = XTypeGroup(label: 'ZIP', extensions: ['zip'], uniformTypeIdentifiers: ['public.zip-archive']);
const csvType = XTypeGroup(label: 'CSV', extensions: ['csv'], uniformTypeIdentifiers: ['public.comma-separated-values-text']);
