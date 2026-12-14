/// 상품 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - 선물 상품 표(이름·가격·재고·예약·사진·활성) + 추가·수정
///   - 사진 업로드 PNG/JPG/WebP 5MB (ImageUploadButton / pickImageFile)
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const productsScreenSpec = ScreenSpec(
  title: "상품",
  legacyFiles: ["legacy_python/static/admin/admin.js  products()"],
  endpoints: ["GET  /api/admin/products · POST /api/admin/products · POST /api/admin/products/<pid> (multipart 사진 포함)"],
  todos: ["선물 상품 표(이름·가격·재고·예약·사진·활성) + 추가·수정", "사진 업로드 PNG/JPG/WebP 5MB (ImageUploadButton / pickImageFile)"],
);

class ProductsScreen extends StatelessWidget {
  const ProductsScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: productsScreenSpec);
}
