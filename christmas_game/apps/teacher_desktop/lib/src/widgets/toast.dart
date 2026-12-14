/// 토스트·결과 알림 (legacy admin.js toast() / result()).
library;

import 'package:material_ui/material_ui.dart';

import '../api/api_client.dart';

/// MaterialApp.scaffoldMessengerKey 에 연결된다(app.dart).
final GlobalKey<ScaffoldMessengerState> messengerKey = GlobalKey<ScaffoldMessengerState>();

/// 화면 아래 짧은 알림 (3.2초).
void showToast(String msg, {bool error = false}) {
  final m = messengerKey.currentState;
  if (m == null) return;
  m.hideCurrentSnackBar();
  m.showSnackBar(
    SnackBar(
      content: Text(msg),
      duration: const Duration(milliseconds: 3200),
      backgroundColor: error ? Colors.red.shade700 : null,
      behavior: SnackBarBehavior.floating,
      width: 560,
    ),
  );
}

/// 오류 알림 창 (legacy alert()).
Future<void> showErrorDialog(BuildContext context, String msg, {String title = '알림'}) {
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SelectableText(msg),
      actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('확인'))],
    ),
  );
}

/// legacy result(d, okMsg): 성공이면 토스트(서버 message 우선), 실패면 오류 창. 취소면 false.
Future<bool> showResult(BuildContext context, ApiResult r, [String? okMsg]) async {
  if (r.cancelled) return false;
  if (r.ok) {
    showToast(r.message ?? okMsg ?? '저장했습니다.');
    return true;
  }
  if (context.mounted) await showErrorDialog(context, r.errorText);
  return false;
}
