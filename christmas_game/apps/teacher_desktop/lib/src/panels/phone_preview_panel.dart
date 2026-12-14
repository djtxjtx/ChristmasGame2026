/// 📱 휴대폰 화면 미리보기 (v4.0): 실제 학생 화면을 320 · 375 · 430 px 폭으로 나란히.
///
/// Flutter 데스크톱에는 Windows·macOS·Linux 모두에서 쓸 수 있는 앱 안 WebView 가 없다
/// (webview_flutter 는 Windows·Linux 미지원, desktop_webview_window 는 따로 뜨는 창 + Linux 는 WebKitGTK 개발 패키지 필요).
/// 그래서 내장 서버의 관리자 전용 페이지 `/admin/phone_preview` 를 **기본 브라우저**로 연다.
/// 브라우저에는 앱의 관리자 쿠키가 없으므로 `POST /api/admin/phone_preview/ticket` 으로 30분짜리 표를 받아 주소에 붙인다.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../widgets/file_pickers.dart';
import '../widgets/panel.dart';
import '../widgets/toast.dart';

/// 미리보기 페이지를 브라우저로 연다. 성공하면 연 주소.
Future<String?> openPhonePreview(WidgetRef ref, BuildContext context, {String path = '/'}) async {
  final api = ref.read(apiClientProvider);
  final r = await api.post('/api/admin/phone_preview/ticket', {'path': path});
  if (!r.ok) {
    if (context.mounted) await showResult(context, r);
    return null;
  }
  final url = '${browserBase(api)}${r['url']}';
  final opened = await ref.read(filePickersProvider).openUrl(Uri.parse(url));
  if (!opened) {
    showToast('브라우저를 열 수 없습니다: $url', error: true);
    return null;
  }
  showToast('브라우저에서 휴대폰 화면 미리보기를 열었습니다.');
  return url;
}

class PhonePreviewPanel extends ConsumerWidget {
  /// 처음 열 학생 화면 경로
  final String path;
  final String title;
  final String buttonLabel;
  final List<Widget> extra;
  const PhonePreviewPanel({
    super.key,
    this.path = '/',
    this.title = '📱 휴대폰 화면 미리보기 (320 · 375 · 430 px)',
    this.buttonLabel = '휴대폰 화면 미리보기 열기',
    this.extra = const [],
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Panel(
      key: const Key('phone-preview-panel'),
      title: title,
      children: [
        const Muted(
          '실제 학생 화면을 작은 휴대폰(320px)·보통 휴대폰(375px)·큰 휴대폰(430px) 폭으로 나란히 보여 줍니다. '
          '기본 브라우저에서 열리며(이 컴퓨터에서만, 30분 동안), 위쪽 버튼으로 로그인·미션 지도·상점·랭킹 화면을 바꿔 볼 수 있습니다.',
        ),
        const SizedBox(height: 6),
        RowWrap(
          children: [
            FilledButton.icon(
              key: const Key('open-phone-preview'),
              onPressed: () => openPhonePreview(ref, context, path: path),
              icon: const Icon(Icons.phone_android),
              label: Text(buttonLabel),
            ),
            ...extra,
          ],
        ),
      ],
    );
  }
}
