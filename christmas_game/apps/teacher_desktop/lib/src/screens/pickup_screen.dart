/// 선물 수령 확인 — **TODO: 아직 placeholder**. 구현하는 사람은 이 파일만 바꾸면 된다(다른 화면과 충돌 없음).
///
/// 옮길 기능 (legacy):
///   - 5자리 수령 번호 입력 → 학생 이름·학년·선물 목록 표시(선생님이 얼굴 확인)
///   - [수령 완료] (추가 차감 없음)
///   - 웹캠 QR 읽기(legacy jsQR)는 데스크톱에서 선택 사항 — 카메라 플러그인 필요 시 README 에 적기
///   - 선생님 휴대폰용 /admin/pickup 웹 화면은 서버에 그대로 있음(원격 관리 정책)
///
/// 패턴: ConsumerStatefulWidget + `ref.read(apiClientProvider)` (ApiClient) + PollingMixin(필요하면) +
/// widgets/ (CgTable, confirmDialog(typeToConfirm:), showToast/showResult, ImageUploadButton, LimitedTextField) +
/// util/ko_format.dart (fmtT·hhmm). 자세한 규칙: apps/teacher_desktop/SCREENS.md
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/placeholder_screen.dart';

const pickupScreenSpec = ScreenSpec(
  title: "선물 수령 확인",
  legacyFiles: ["legacy_python/static/admin/pickup.html · pickup.js · pickup.css", "legacy_python/app/pickup.py"],
  endpoints: ["GET  /api/admin/pickup/lookup?code=<5자리>", "POST /api/admin/pickup/complete {order_ids}", "GET  /api/admin/pickup/unpicked"],
  todos: [
    "5자리 수령 번호 입력 → 학생 이름·학년·선물 목록 표시(선생님이 얼굴 확인)",
    "[수령 완료] (추가 차감 없음)",
    "웹캠 QR 읽기(legacy jsQR)는 데스크톱에서 선택 사항 — 카메라 플러그인 필요 시 README 에 적기",
    "선생님 휴대폰용 /admin/pickup 웹 화면은 서버에 그대로 있음(원격 관리 정책)",
  ],
);

class PickupScreen extends StatelessWidget {
  const PickupScreen({super.key});

  @override
  Widget build(BuildContext context) => const PlaceholderScreen(spec: pickupScreenSpec);
}
