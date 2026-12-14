// 위젯 테스트: 서버 상태 창 · 관리자 최초 설정 · 로그인 · 메뉴 셸 · 배지 · 글자 확인 창.
import 'package:cg_teacher_desktop/src/screens/admin_menu.dart';
import 'package:cg_teacher_desktop/src/widgets/confirm_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fakes.dart';

Future<void> _big(WidgetTester t) async {
  t.view.physicalSize = const Size(1500, 1100);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

Future<void> _startAndOpenAdmin(WidgetTester t) async {
  await t.pump(const Duration(milliseconds: 400)); // 자동 서버 시작
  await t.pump();
  await t.tap(find.byKey(const Key('tab-admin')));
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('서버 상태 창: 자동 시작 → 실행 중, 주소 표시, 중지', (t) async {
    await _big(t);
    final b = FakeBackend();
    await t.pumpWidget(fakeApp(b));
    expect(find.text('서버가 꺼져 있습니다.'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    expect(find.text('● 서버 실행 중 — 관리자 화면에서 행사를 관리하세요.'), findsOneWidget);
    expect(find.text('http://192.168.0.10:8080'), findsOneWidget);
    expect(find.textContaining('접속 중인 휴대폰'), findsOneWidget);
    for (final label in ['관리자 화면 열기', '랭킹 대형 화면', '연결 테스트 페이지', '데이터 폴더', '방화벽 안내']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await t.tap(find.byKey(const Key('server-stop')));
    await t.pump();
    await t.pump();
    expect(find.text('서버가 꺼져 있습니다.'), findsOneWidget);
  });

  testWidgets('자동 재시작 알림이 상태 창에 보인다', (t) async {
    await _big(t);
    final b = FakeBackend();
    final e = FakeEngine(b);
    await t.pumpWidget(fakeApp(b, engine: e));
    await t.pump(const Duration(milliseconds: 400));
    await e.simulateCrash();
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('info-line')), findsOneWidget);
    expect(find.textContaining('자동으로 다시 시작'), findsOneWidget);
  });

  testWidgets('최초 설정: 두 비밀번호가 다르면 오류, 같으면 메뉴 셸', (t) async {
    await _big(t);
    final b = FakeBackend(pwSet: false);
    await t.pumpWidget(fakeApp(b));
    await _startAndOpenAdmin(t);
    expect(find.byKey(const Key('admin-setup-form')), findsOneWidget);
    expect(find.textContaining('처음 실행입니다.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('admin-pw')), 'abcdef');
    await t.enterText(find.byKey(const Key('admin-pw2')), 'abcdeX');
    await t.tap(find.byKey(const Key('admin-submit')));
    await t.pump();
    expect(find.text('두 비밀번호가 다릅니다.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('admin-pw2')), 'abcdef');
    await t.tap(find.byKey(const Key('admin-submit')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('admin-shell')), findsOneWidget);
    expect(b.calls, contains('POST /api/admin/setup'));
    // 모든 legacy 메뉴가 있다
    for (final m in adminMenus) {
      expect(find.byKey(Key('nav-${m.key}')), findsOneWidget, reason: m.label);
    }
    // 대시보드가 기본 화면
    expect(find.text('NFC 행사 대시보드'), findsOneWidget);
    expect(find.byKey(const Key('kpi-total-students')), findsOneWidget);
    expect(find.byKey(const Key('event-panel')), findsOneWidget);
  });

  testWidgets('로그인: 틀린 비밀번호 → 오류, 맞으면 셸 → 메뉴 이동 → 로그아웃', (t) async {
    await _big(t);
    final b = FakeBackend(pwSet: true, pendingOrders: 2);
    await t.pumpWidget(fakeApp(b));
    await _startAndOpenAdmin(t);
    expect(find.byKey(const Key('admin-login-form')), findsOneWidget);
    expect(find.byKey(const Key('admin-pw2')), findsNothing);
    await t.enterText(find.byKey(const Key('admin-pw')), 'wrong');
    await t.tap(find.byKey(const Key('admin-submit')));
    await t.pump();
    expect(find.text('비밀번호가 맞지 않습니다.'), findsOneWidget);
    await t.enterText(find.byKey(const Key('admin-pw')), 'secret1');
    await t.tap(find.byKey(const Key('admin-submit')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('admin-shell')), findsOneWidget);
    // 승인 대기 배지
    expect(find.byKey(const Key('badge-orders')), findsOneWidget);
    // 협찬·홍보 화면(이전 placeholder → 구현 완료)
    await t.tap(find.byKey(const Key('nav-promo')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('promo-screen')), findsOneWidget);
    expect(find.byKey(const Key('placeholder-screen')), findsNothing);
    // 구현된 화면
    await t.tap(find.byKey(const Key('nav-event')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('event-results')), findsOneWidget);
    // 세션이 끊기면(401 admin_login) 로그인 화면으로
    b.loggedIn = false;
    await t.tap(find.byKey(const Key('nav-dash')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('admin-login-form')), findsOneWidget);
    // 다시 로그인 후 로그아웃
    await t.enterText(find.byKey(const Key('admin-pw')), 'secret1');
    await t.tap(find.byKey(const Key('admin-submit')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(find.byKey(const Key('admin-logout')));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('admin-login-form')), findsOneWidget);
  });

  testWidgets('도움 요청 배지와 패널', (t) async {
    await _big(t);
    final b = FakeBackend(
      pwSet: true,
      helpOpen: [
        {'id': 1, 'name': '김철수', 'grade': '초3', 'reason_label': '비밀번호', 'status': 'open', 'created_at': 1, 'screen_label': '지도'},
      ],
    );
    b.loggedIn = true;
    await t.pumpWidget(fakeApp(b));
    await _startAndOpenAdmin(t);
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('badge-dash')), findsOneWidget);
    expect(find.byKey(const Key('help-row-1')), findsOneWidget);
    expect(find.text('🔔 알림음 켜짐'), findsOneWidget);
    await t.tap(find.byKey(const Key('help-mute')));
    await t.pump();
    expect(find.text('🔇 알림음 꺼짐'), findsOneWidget);
  });

  testWidgets('글자 입력 확인 창: 정확히 입력해야 확인 버튼이 켜진다', (t) async {
    bool? result;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () async => result = await confirmDialog(c, message: '삭제할까요?', typeToConfirm: '홍길동', danger: true, confirmLabel: '삭제'),
            child: const Text('go'),
          ),
        ),
      ),
    );
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    FilledButton ok() => t.widget<FilledButton>(find.byKey(const Key('confirm-ok')));
    expect(ok().onPressed, isNull);
    await t.enterText(find.byKey(const Key('confirm-type-field')), '홍길');
    await t.pump();
    expect(ok().onPressed, isNull);
    await t.enterText(find.byKey(const Key('confirm-type-field')), '홍길동');
    await t.pump();
    expect(ok().onPressed, isNotNull);
    await t.tap(find.byKey(const Key('confirm-ok')));
    await t.pumpAndSettle();
    expect(result, isTrue);
  });
}
