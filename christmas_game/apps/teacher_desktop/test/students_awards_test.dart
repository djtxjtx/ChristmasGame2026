// 위젯 테스트: [학생] (검색·학년대 필터·PIN 확인·학년 변경 확인·이름 입력 삭제·명단 미리보기→고치기→다시 검사→등록→결과)
// · [코인·별 지급] (학생 고르기 → 확인 창 → 지급, 기록 취소, 내역·지급에서 넘어오면 그 학생이 골라져 있음).
import 'dart:convert';
import 'dart:typed_data';

import 'package:cg_teacher_desktop/src/api/api_client.dart';
import 'package:cg_teacher_desktop/src/engine/server_engine.dart';
import 'package:cg_teacher_desktop/src/screens/students_screen.dart';
import 'package:cg_teacher_desktop/src/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fakes.dart';
import 'support/screen_fakes.dart';

Map<String, Object?> _st(int id, String name, String grade, {bool disabled = false}) => {
  'id': id,
  'name': name,
  'grade': grade,
  'grade_check': false,
  'level': 'lv2',
  'level_name': '새싹',
  'coins_earned': 120,
  'coins_spent': 20,
  'coins_reserved': 0,
  'coins_balance': 100,
  'stars': 4,
  'done': 1,
  'total': 3,
  'disabled': disabled,
  'locked': false,
  'last_seen': 1766540000,
};

Map<String, Object?> _row(String name, String grade, String pin, String status, String msg, [Map<String, String> errors = const {}]) => {
  'name': name,
  'grade': grade,
  'pin': pin,
  'status': status,
  'message': msg,
  'errors': errors,
};

RoutedBackend _backend() {
  final b = RoutedBackend();
  final students = [_st(1, '김산타', '초3'), _st(2, '이루돌', '중1'), _st(3, '박눈꽃', '고2', disabled: true)];
  b.on(
    '/api/admin/students',
    (m, p, body) => {
      'ok': true,
      'students': students,
      'can_view_pin': true,
      'grades': ['초1', '초2', '초3', '초4', '초5', '초6', '중1', '중2', '중3', '고1', '고2', '고3'],
    },
  );
  b.on('/api/admin/students/1/pin', (m, p, body) => {'ok': true, 'pin': '4821'});
  b.on('/api/admin/students/2/delete', (m, p, body) => {'ok': true, 'message': "'이루돌' 학생 계정을 삭제했습니다. (삭제 전 백업: x.db)"});
  b.on(
    '/api/admin/students/1/ledger',
    (m, p, body) => {
      'ok': true,
      'ledger': [
        {'id': 9, 'what': '눈싸움', 'coins': 10, 'stars': 1, 'at': 1766540000, 'cancelled': false},
      ],
    },
  );
  b.on(
    '/api/admin/rank_groups',
    (m, p, body) => {
      'ok': true,
      'groups': [
        {
          'key': 'low',
          'name': '저학년',
          'grades': ['초1', '초2', '초3'],
        },
        {
          'key': 'mid',
          'name': '중등',
          'grades': ['중1', '중2', '중3'],
        },
      ],
    },
  );
  b.on('/api/admin/roster/status', (m, p, body) => {'ok': true, 'login_qr_enabled': true, 'allow_signup': false, 'can_print_cards': true, 'has_wifi': false});
  b.on(
    '/api/admin/roster/preview',
    (m, p, body) => {
      'ok': true,
      'rows': [
        _row('최트리', '초2', '', 'ok', '등록 가능 (비밀번호 자동)'),
        _row('정', '초9', '', 'error', '이름은 한글 2~10자 / 학년은 초1~초6·중1~중3·고1~고3', {'name': '이름은 한글 2~10자', 'grade': '학년은 초1~초6·중1~중3·고1~고3'}),
        _row('김산타', '초3', '', 'skip', '이미 등록된 이름 — 건너뜀'),
      ],
      'summary': {'ok': 1, 'skip': 1, 'error': 1},
    },
  );
  b.on('/api/admin/roster/validate', (m, p, body) {
    final rows = (body['rows'] as List).cast<Map>();
    final out = [
      for (final r in rows)
        r['name'] == '김산타'
            ? _row('${r['name']}', '${r['grade']}', '${r['pin']}', 'skip', '이미 등록된 이름 — 건너뜀')
            : ('${r['name']}'.length >= 2 && '${r['grade']}' != '초9')
            ? _row('${r['name']}', '${r['grade']}', '${r['pin']}', 'ok', '등록 가능')
            : _row('${r['name']}', '${r['grade']}', '${r['pin']}', 'error', '오류', {'name': 'x'}),
    ];
    return {
      'ok': true,
      'rows': out,
      'summary': {
        'ok': out.where((r) => r['status'] == 'ok').length,
        'skip': out.where((r) => r['status'] == 'skip').length,
        'error': out.where((r) => r['status'] == 'error').length,
      },
    };
  });
  b.on(
    '/api/admin/roster/register',
    (m, p, body) => {
      'ok': true,
      'result_id': 'abc123',
      'counts': {'registered': 2, 'skipped': 1, 'errors': 0},
      'rows': [
        {'row': 1, 'name': '최트리', 'grade': '초2', 'status': 'registered', 'message': '', 'id': 10},
        {'row': 2, 'name': '정하늘', 'grade': '초4', 'status': 'registered', 'message': '', 'id': 11},
        {'row': 3, 'name': '김산타', 'grade': '초3', 'status': 'skip', 'message': '', 'id': null},
      ],
      'can_download': true,
      'message': '등록 2명 / 건너뜀 1명 / 오류 0명',
    },
  );
  // 코인·별 지급
  b.on(
    '/api/admin/activities',
    (m, p, body) => {
      'ok': true,
      'activities': [
        {'id': 'r_1', 'name': '눈싸움', 'coins': 15, 'stars': 1, 'ready_sec': 5, 'play_sec': 60},
      ],
    },
  );
  b.on('/api/admin/awards/7/cancel', (m, p, body) => {'ok': true, 'message': '지급을 취소했습니다.'});
  b.on('/api/admin/awards', (m, p, body) {
    if (m == 'POST') return {'ok': true, 'message': '${(body['student_ids'] as List).length}명에게 지급했습니다.', 'done': body['student_ids'], 'errors': []};
    return {
      'ok': true,
      'history': [
        {'id': 7, 'student_id': 1, 'name': '김산타', 'coins': 10, 'stars': 0, 'activity': '줄넘기', 'memo': '', 'at': 1766540000, 'cancelled': false, 'is_cancel': false},
      ],
    };
  });
  b.on(
    '/api/admin/duels',
    (m, p, body) => {
      'ok': true,
      'duels': [
        {'id': 1, 'a_name': '김산타', 'b_name': '이루돌', 'bet': 10, 'status': 'settled', 'winner_name': '김산타', 'created_at': 1766540000},
      ],
      'settings': {},
    },
  );
  return b;
}

void main() {
  testWidgets('학생: 표·검색·학년대 필터·PIN 확인·이름 입력 삭제·내역→지급 화면 이동', (t) async {
    await bigView(t);
    final b = _backend();
    await openMenu(t, b, 'students');
    expect(find.byKey(const Key('students-screen')), findsOneWidget);
    expect(find.byKey(const Key('st-disable-1')), findsOneWidget);
    expect(find.byKey(const Key('st-disable-3')), findsOneWidget);
    expect(find.text('총 3명 · "완료"는 현재 활성 미션 기준'), findsOneWidget);

    // 검색
    await t.enterText(find.byKey(const Key('st-search')), '루돌');
    await t.pump();
    expect(find.byKey(const Key('st-disable-1')), findsNothing);
    expect(find.byKey(const Key('st-disable-2')), findsOneWidget);
    await t.enterText(find.byKey(const Key('st-search')), '');
    await t.pump();

    // 학년대 필터: 저학년 → 김산타만
    await t.tap(find.byKey(const Key('band-filter')));
    await t.pumpAndSettle();
    await t.tap(find.text('저학년 (초1·초2·초3)').last);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('st-disable-1')), findsOneWidget);
    expect(find.byKey(const Key('st-disable-2')), findsNothing);
    await t.tap(find.byKey(const Key('band-filter')));
    await t.pumpAndSettle();
    await t.tap(find.text('모든 학년대').last);
    await t.pumpAndSettle();

    // PIN 확인 (이 컴퓨터)
    expect(find.text('4821'), findsNothing);
    await t.ensureVisible(find.byKey(const Key('st-pin-view-1')));
    await t.pump();
    await t.tap(find.byKey(const Key('st-pin-view-1')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('4821'), findsOneWidget);

    // 삭제: 이름을 그대로 입력해야 함
    await t.ensureVisible(find.byKey(const Key('st-delete-2')));
    await t.pump();
    await t.tap(find.byKey(const Key('st-delete-2')));
    await t.pumpAndSettle();
    FilledButton ok() => t.widget<FilledButton>(find.byKey(const Key('confirm-ok')));
    expect(ok().onPressed, isNull);
    await t.enterText(find.byKey(const Key('confirm-type-field')), '이루돌');
    await t.pump();
    await t.tap(find.byKey(const Key('confirm-ok')));
    await t.pumpAndSettle();
    expect(b.bodiesFor('POST', '/api/admin/students/2/delete').single['confirm_name'], '이루돌');

    // 내역·지급 → [이 학생에게 코인·별 지급] → 코인·별 지급 화면에 그 학생이 골라져 있음
    await t.ensureVisible(find.byKey(const Key('st-ledger-1')));
    await t.pump();
    await t.tap(find.byKey(const Key('st-ledger-1')));
    await t.pumpAndSettle();
    expect(find.text('김산타 학생의 코인·별 내역'), findsOneWidget);
    expect(find.text('+10'), findsOneWidget);
    await t.tap(find.byKey(const Key('ledger-give')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('awards-screen')), findsOneWidget);
    expect(find.text('1명 선택'), findsOneWidget);
    await closeApp(t);
  });

  testWidgets('명단 등록: 파일 → 미리보기(오류 표시) → 칸 고치기 → 다시 검사 → 등록(확인) → 결과', (t) async {
    await bigView(t);
    final b = _backend();
    // 파일 창 대신 고른 파일을 돌려주는 화면을 직접 띄운다(관리자 셸 없이).
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          apiClientProvider.overrideWithValue(FakeApi(b)),
          engineInfoProvider.overrideWithValue(const EngineInfo(dataDir: '/tmp/cg-test-data', programDir: '/tmp/cg-program')),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: StudentsScreen(
              rosterPicker: () async => UploadFile(filename: 'roster.csv', bytes: Uint8List.fromList(utf8.encode('이름,학년\n')), contentType: 'text/csv'),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('roster-panel')), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('roster-open')));
    await t.pump();
    await t.tap(find.byKey(const Key('roster-open')));
    await t.pump();
    await t.ensureVisible(find.byKey(const Key('roster-file')));
    await t.pump();
    await t.tap(find.byKey(const Key('roster-file')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('roster-preview')), findsOneWidget);
    expect(find.text('오류 1명'), findsOneWidget);
    expect(find.text('등록 (1명)'), findsOneWidget);
    expect(find.textContaining('오류 · 이름은 한글 2~10자'), findsOneWidget);

    // 2번 줄 고치기
    await t.enterText(find.byKey(const Key('rr-1-name')), '정하늘');
    await t.enterText(find.byKey(const Key('rr-1-grade')), '초4');
    await t.ensureVisible(find.byKey(const Key('roster-revalidate')));
    await t.pump();
    await t.tap(find.byKey(const Key('roster-revalidate')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    final vb = b.bodiesFor('POST', '/api/admin/roster/validate').single['rows'] as List;
    expect((vb[1] as Map)['name'], '정하늘');
    expect(find.text('오류 0명'), findsOneWidget);
    expect(find.text('등록 (2명)'), findsOneWidget);

    await t.ensureVisible(find.byKey(const Key('roster-register')));
    await t.pump();
    await t.tap(find.byKey(const Key('roster-register')));
    await t.pumpAndSettle();
    expect(find.textContaining('2명을 등록합니다.'), findsOneWidget);
    expect(b.calls.where((c) => c.contains('roster/register')), isEmpty); // 확인 전에는 등록 안 함
    await t.tap(find.byKey(const Key('confirm-ok')));
    await t.pumpAndSettle();
    expect(b.bodiesFor('POST', '/api/admin/roster/register').single['rows'], hasLength(3));
    expect(find.byKey(const Key('roster-result')), findsOneWidget);
    expect(find.text('등록 2명 / 건너뜀 1명 / 오류 0명'), findsWidgets);
    expect(find.byKey(const Key('roster-result-xlsx')), findsOneWidget);
    expect(find.text('새로 등록한 2명 로그인 카드 인쇄'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('코인·별 지급: 활동 선택 → 학생 선택 → 확인 창 → 지급(request_key) · 기록 취소 · 대결 목록', (t) async {
    await bigView(t);
    final b = _backend();
    await openMenu(t, b, 'awards');
    expect(find.byKey(const Key('awards-screen')), findsOneWidget);
    expect(find.text('학생을 선택하세요'), findsOneWidget);
    // 사용 중지 학생은 목록에 없음
    expect(find.byKey(const Key('award-st-3')), findsNothing);
    expect(find.text('김산타 vs 이루돌'), findsOneWidget);

    await t.ensureVisible(find.byKey(const Key('award-act')));
    await t.pump();
    await t.tap(find.byKey(const Key('award-act')));
    await t.pumpAndSettle();
    await t.tap(find.text('눈싸움 (코인 15, 별 1)').last);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('award-select-visible')));
    await t.pump();
    await t.tap(find.byKey(const Key('award-select-visible')));
    await t.pump();
    expect(find.text('선택한 2명에게 지급 (코인 15, 별 1)'), findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('award-give')));
    await t.pump();
    await t.tap(find.byKey(const Key('award-give')));
    await t.pumpAndSettle();
    expect(find.textContaining('위 2명에게 코인 15, 별 1을(를) 지급할까요?'), findsOneWidget);
    await t.tap(find.byKey(const Key('confirm-ok')));
    await t.pumpAndSettle();
    final body = b.bodiesFor('POST', '/api/admin/awards').single;
    expect(body['student_ids'], unorderedEquals([1, 2]));
    expect(body['coins'], 15);
    expect(body['stars'], 1);
    expect(body['activity'], '눈싸움');
    expect('${body['request_key']}', isNotEmpty);

    // 기록 취소
    await t.ensureVisible(find.byKey(const Key('award-cancel-7')));
    await t.pump();
    await t.tap(find.byKey(const Key('award-cancel-7')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirm-ok')));
    await t.pumpAndSettle();
    expect(b.calls, contains('POST /api/admin/awards/7/cancel'));
    await closeApp(t);
  });
}
