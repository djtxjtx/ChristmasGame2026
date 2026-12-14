/// 파일 창·브라우저 열기를 한 곳에 모은 것 (협찬·홍보 관리, 운영 설정, 휴대폰 미리보기가 쓴다).
/// 테스트(위젯·통합)는 [filePickersProvider] 를 바꿔 끼워 파일 창 없이 업로드·저장·브라우저 열기를 확인한다.
library;

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_client.dart';
import 'image_upload.dart';
import 'toast.dart';

class FilePickers {
  const FilePickers();

  /// PNG/JPG/WebP, 5MB 이하 (image_upload.dart pickImageFile 과 같은 검사)
  Future<UploadFile?> pickImage({String field = 'file'}) => pickImageFile(field: field);

  /// 아무 파일 하나 (zip 가져오기 등). 취소면 null.
  Future<UploadFile?> pickFile(List<XTypeGroup> types, {String field = 'file', String contentType = 'application/octet-stream', int? maxBytes}) async {
    final f = await openFile(acceptedTypeGroups: types);
    if (f == null) return null;
    if (maxBytes != null && await f.length() > maxBytes) {
      showToast('파일이 너무 큽니다.', error: true);
      return null;
    }
    return UploadFile(field: field, filename: f.name, bytes: await f.readAsBytes(), contentType: contentType);
  }

  /// 저장 창 → 고른 경로 (취소면 null)
  Future<String?> saveLocation(String suggestedName, List<XTypeGroup> types) async =>
      (await getSaveLocation(suggestedName: suggestedName, acceptedTypeGroups: types))?.path;

  /// 기본 브라우저로 주소 열기
  Future<bool> openUrl(Uri url) => launchUrl(url);
}

final filePickersProvider = Provider<FilePickers>((ref) => const FilePickers());

/// 관리자 세션으로 파일을 받아 저장 창에서 고른 곳에 쓴다 (util/files.dart saveDownload 와 같고, 파일 창만 [pickers] 로).
Future<String?> saveDownloadWith(FilePickers pickers, ApiClient api, String path, {required String suggestedName, List<XTypeGroup> types = const []}) async {
  final loc = await pickers.saveLocation(suggestedName, types);
  if (loc == null) return null;
  final d = await api.download(path);
  if (!d.ok) {
    showToast('파일을 받지 못했습니다 (${d.status}).', error: true);
    return null;
  }
  await File(loc).writeAsBytes(d.bytes, flush: true);
  showToast('저장했습니다: $loc');
  return loc;
}

/// 앱이 부르는 서버 주소(127.0.0.1)를 브라우저용 localhost 주소로 (openPrintPage 와 같은 규칙)
String browserBase(ApiClient api) => api.baseUrl.replaceFirst('127.0.0.1', 'localhost');
