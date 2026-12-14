/// 이미지 고르기 (테스트에서 바꿔 끼울 수 있게 한 겹 감싼 것).
/// 실제: [pickImageFile] (파일 창, PNG/JPG/WebP, 5MB). 통합·위젯 테스트는 파일 창을 열 수 없어서
/// [debugImagePickOverride] 에 정해 둔 파일을 쓴다.
library;

import '../api/api_client.dart';
import 'image_upload.dart';
import 'toast.dart';

/// 올리기 전 빠른 확인 (pickImageFile 과 같은 문구). 문제 없으면 null.
String? checkImageUpload(String filename, int length) {
  if (imageContentType(filename) == null) return 'PNG·JPG·WebP 이미지만 올릴 수 있습니다(SVG 불가).';
  if (length > maxUploadBytes) return '5MB 이하 이미지만 올릴 수 있습니다.';
  return null;
}

/// 테스트 전용: null 이 아니면 파일 창 대신 이것을 부른다.
Future<UploadFile?> Function()? debugImagePickOverride;

/// 이미지 하나 고르기 (취소·형식 오류·5MB 초과면 null).
Future<UploadFile?> pickImageForUpload({String field = 'file'}) async {
  final o = debugImagePickOverride;
  if (o != null) {
    final f = await o();
    if (f == null) return null;
    final err = checkImageUpload(f.filename, f.bytes.length);
    if (err != null) {
      showToast(err, error: true);
      return null;
    }
    return UploadFile(field: field, filename: f.filename, bytes: f.bytes, contentType: f.contentType);
  }
  return pickImageFile(field: field);
}
