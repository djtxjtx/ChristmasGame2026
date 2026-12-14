// 위젯 테스트: [교환 승인] (필터·일괄 선택·확인 창·결과·거절 사유) · [선물 수령] (번호 조회 → 수령 완료, 미수령 목록).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/screen_fakes.dart';

Map<String, Object?> _order(int id, String status, {String student = '김산타', String? code}) => {
  'id': id,
  'status': status,
  'created_at': 1766540000 + id,
  'student': student,
  'grade': '초3',
  'product': '초코바',
  'qty': 1,
  'price_each': 30,
  'coins_earned': 100,
  'coins_spent': 0,
  'stock': 5,
  'fail_label': '',
  'pickup_code': code,
  'reject_reason': null,
};

RoutedBackend _ordersBackend() {
  final b = RoutedBackend();
  final orders = [_order(1, 'pending'), _order(2, 'pending', student: '이루돌'), _order(3, 'approved', code: '12345')];
  b.on(
    '/api/admin/order_batch/list',
    (m, p, body) => {
      'ok': true,
      'orders': orders,
      'products': [
        {'id': 1, 'name': '초코바', 'stock': 5},
      ],
      'bands': [
        {
          'key': 'low',
          'name': '저학년',
          'grades': ['초1', '초2', '초3'],
        },
      ],
      'presets': ['재고가 없어요', '코인이 부족해요'],
      'reason_max': 60,
      'shop_open': false,
      'unpicked': 1,
    },
  );
  b.on(
    '/api/admin/order_batch/preview',
    (m, p, body) => {
      'ok': true,
      'count': 1,
      'coins': 30,
      'products': [
        {'product_id': 1, 'name': '초코바', 'stock_before': 5, 'deduct': 1, 'stock_after': 4},
      ],
      'fails': [
        {'id': 2, 'kind': 'coins', 'student': '이루돌', 'product': '초코바', 'label': '코인 부족'},
      ],
      'summary': '승인 1건 / 실패 1건(코인 부족 1)',
    },
  );
  b.on(
    '/api/admin/order_batch/approve',
    (m, p, body) => {
      'ok': true,
      'message': '승인 1건 / 실패 1건(코인 부족 1)',
      'approved': [1],
      'fails': [
        {'id': 2, 'kind': 'coins', 'label': '코인 부족', 'message': '코인이 부족합니다.'},
      ],
    },
  );
  b.on('/api/admin/order_batch/reject', (m, p, body) => {'ok': true, 'message': '거절 1건', 'rejected': [2], 'skipped': []});
  b.on(
    '/api/admin/pickup/unpicked',
    (m, p, body) => {
      'ok': true,
      'rows': [
        {'order_id': 3, 'code': '12345', 'student': '김산타', 'grade': '초3', 'product': '초코바', 'qty': 1},
      ],
    },
  );
  return b;
}

void main() {
  testWidgets('교환 승인: 대기 중 전체 선택 → 확인 창(건수·코인·재고·실패) → 승인 → 결과 상자', (t) async {
    await bigView(t);
    final b = _ordersBackend();
    await openMenu(t, b, 'orders');
    expect(find.byKey(const Key('orders-screen')), findsOneWidget);
    expect(find.byKey(const Key('ord-closed')), findsOneWidget); // 교환 신청 마감 안내
    expect(find.textContaining('자동 승인은 없습니다'), findsOneWidget);
    expect(find.byKey(const Key('ord-chk-1')), findsOneWidget);
    expect(find.text('수령 번호 12345', findRichText: true), findsOneWidget); // 승인됨 → 수령 번호
    expect(find.byKey(const Key('ord-deliver-3')), findsOneWidget);
    expect(find.text('선택 0건'), findsOneWidget);

    await t.tap(find.byKey(const Key('ord-select-all')));
    await t.pump();
    expect(find.text('선택 2건'), findsOneWidget);

    await t.tap(find.byKey(const Key('ord-approve-sel')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    // 확인 창이 떴고, 아직 승인하지 않았다 (자동 승인 없음)
    expect(find.byKey(const Key('ord-preview')), findsOneWidget);
    expect(b.calls.where((c) => c.contains('order_batch/approve')), isEmpty);
    expect(b.bodiesFor('POST', '/api/admin/order_batch/preview').single['ids'], unorderedEquals([1, 2]));
    final summary = t.widget<Text>(find.byKey(const Key('pv-summary'))).textSpan!.toPlainText();
    expect(summary, '승인할 신청 1건 · 차감될 코인 합계 30');
    expect(find.textContaining('승인되지 않을 신청 1건'), findsOneWidget);
    expect(find.text('#2 이루돌 · 초코바 — 코인 부족'), findsOneWidget);
    await t.tap(find.byKey(const Key('ord-confirm-approve')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(b.bodiesFor('POST', '/api/admin/order_batch/approve').single['ids'], unorderedEquals([1, 2]));
    expect(find.byKey(const Key('ord-result')), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('ord-result-text'))).data, '승인 1건 / 실패 1건(코인 부족 1)');
    expect(find.text('#2 — 코인 부족 (코인이 부족합니다.) · 승인 대기로 남겨 두었습니다'), findsOneWidget);
    await closeApp(t);
  });

  testWidgets('교환 승인: 건별 거절 → 사유 프리셋 → 거절 / 확인 창에서 취소하면 아무것도 안 함', (t) async {
    await bigView(t);
    final b = _ordersBackend();
    await openMenu(t, b, 'orders');
    await t.tap(find.byKey(const Key('ord-reject-2')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('선택 거절 (1건)'), findsOneWidget);
    await t.tap(find.text('재고가 없어요'));
    await t.pump();
    await t.tap(find.byKey(const Key('ord-confirm-reject')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    final body = b.bodiesFor('POST', '/api/admin/order_batch/reject').single;
    expect(body['ids'], [2]);
    expect(body['reason'], '재고가 없어요');

    // 선택 승인 → 확인 창 [취소] → 승인 요청 없음
    await t.tap(find.byKey(const Key('ord-chk-1')));
    await t.pump();
    await t.tap(find.byKey(const Key('ord-approve-sel')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.descendant(of: find.byKey(const Key('ord-preview')), matching: find.text('취소')));
    await t.pump(const Duration(milliseconds: 300));
    expect(b.calls.where((c) => c.contains('order_batch/approve')), isEmpty);

    // 미수령 목록 하위 메뉴
    await t.tap(find.text('미수령 목록'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('미수령 선물 1건'), findsOneWidget);
    expect(find.byKey(const Key('ord-print')), findsOneWidget);
    await closeApp(t);
  });

  testWidgets('선물 수령: 번호 Enter → 학생 카드 → Enter(빈 칸) → 수령 완료, 잘못된 번호 오류', (t) async {
    await bigView(t);
    final b = _ordersBackend();
    var left = 1;
    b.on('/api/admin/pickup/lookup', (m, p, body) {
      if (p.contains('12345')) {
        return {
          'ok': true,
          'message': '수령 대기 중',
          'info': {'order_id': 3, 'code': '12345', 'student': '김산타', 'grade': '초3', 'product': '초코바', 'qty': 1, 'status': 'approved'},
        };
      }
      return {'ok': false, 'error': '수령 번호를 찾을 수 없습니다.'};
    });
    b.on('/api/admin/pickup/complete', (m, p, body) {
      left = 0;
      return {'ok': true, 'message': '수령 완료: 김산타(초3) 초코바 × 1', 'unpicked': left};
    });
    b.on(
      '/api/admin/pickup/unpicked',
      (m, p, body) => {
        'ok': true,
        'rows': [
          if (left > 0) {'order_id': 3, 'code': '12345', 'student': '김산타', 'grade': '초3', 'product': '초코바', 'qty': 1},
        ],
      },
    );
    await openMenu(t, b, 'pickup');
    expect(find.byKey(const Key('pickup-panel')), findsOneWidget);
    expect(find.text('미수령 선물 1건'), findsOneWidget);

    await t.enterText(find.byKey(const Key('pk-input')), '99999');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('수령 번호를 찾을 수 없습니다.'), findsOneWidget);
    expect(find.byKey(const Key('pk-card')), findsNothing);

    await t.enterText(find.byKey(const Key('pk-input')), '12345');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('pk-card')), findsOneWidget);
    expect(find.text('김산타 (초3)'), findsOneWidget);
    expect(b.calls.where((c) => c.contains('pickup/complete')), isEmpty);

    // 빈 칸 Enter = 수령 완료
    await t.enterText(find.byKey(const Key('pk-input')), '');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    final body = b.bodiesFor('POST', '/api/admin/pickup/complete').single;
    expect(body['code'], '12345');
    expect(body['order_id'], 3);
    expect(find.text('✅ 수령 완료: 김산타(초3) 초코바 × 1'), findsOneWidget);
    expect(find.byKey(const Key('pk-card')), findsNothing);
    final leftText = t.widget<Text>(find.byKey(const Key('pk-left'))).textSpan!.toPlainText();
    expect(leftText, '미수령 선물이 0건 남았습니다.');
    await closeApp(t);
  });
}
