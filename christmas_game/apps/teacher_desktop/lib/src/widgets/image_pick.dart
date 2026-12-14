/// 이미지 고르기 + 올리기 전 확인 (PNG/JPG/WebP 만, 5MB 이하 — CLAUDE.md 9). 최종 확인은 서버가 한다.
/// 파일 창은 [FilePickers] (filePickersProvider) 를 거친다 → 테스트는 파일 창 없이 바꿔 끼운다.
library;

import '../api/api_client.dart';
import 'file_pickers.dart';
import 'image_upload.dart';
import 'toast.dart';

/// 올리기 전 빠른 확인 (pickImageFile 과 같은 문구). 문제 없으면 null.
String? checkImageUpload(String filename, int length) {
  if (imageContentType(filename) == null) return 'PNG·JPG·WebP 이미지만 올릴 수 있습니다(SVG 불가).';
  if (length > maxUploadBytes) return '5MB 이하 이미지만 올릴 수 있습니다.';
  return null;
}

/// 이미지 하나 고르기 (취소·형식 오류·5MB 초과면 null, 오류는 토스트).
Future<UploadFile?> pickCheckedImage(FilePickers pickers, {String field = 'file'}) async {
  final f = await pickers.pickImage(field: field);
  if (f == null) return null;
  final err = checkImageUpload(f.filename, f.bytes.length);
  if (err != null) {
    showToast(err, error: true);
    return null;
  }
  return UploadFile(field: field, filename: f.filename, bytes: f.bytes, contentType: imageContentType(f.filename)!);
}
