// 위젯 테스트: 협찬·홍보 관리 (가짜 ApiClient, 파일 창 없이)
import 'dart:io';
import 'dart:typed_data';

import 'package:cg_teacher_desktop/src/api/api_client.dart';
import 'package:cg_teacher_desktop/src/screens/promo_screen.dart';
import 'package:cg_teacher_desktop/src/widgets/toast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/scripted_api.dart';

Map<String, Object?> promoData({List<Map<String, Object?>> sponsors = const [], bool globalOff = false}) => {
  'ok': true,
  'sponsors': sponsors,
  'tiers': [
    {'id': 1, 'name': '등급A', 'archived': 0, 'sort_order': 0},
  ],
  'slots': [
    {'key': 'map_banner', 'label': '미션 지도 하단', 'enabled': 1, 'max_items': 3, 'per_page': 1, 'rotate_sec': 6},
    {'key': 'shop_top', 'label': '선물 상점 상단', 'enabled': 0, 'max_items': 2, 'per_page': 1, 'rotate_sec': 0},
  ],
  'settings': {
    'promo_default_mode': 'hidden',
    'promo_global_off': globalOff,
    'promo_stats_enabled': true,
    'event_name': '테스트 행사',
    'host_logo_url': null,
    'organizer_logo_url': null,
    'academy_logo_url': null,
  },
  'default_modes': {'hidden': '홍보 영역 숨김', 'academy': '학원 자체 홍보 표시'},
  'limits': {'name': 30, 'alt_text': 40, 'short_text': 40, 'long_text': 200, 'memo': 300, 'website': 200, 'event_name': 40},
  'products': [
    {'id': 5, 'name': '상품X', 'sponsor_id': null},
  ],
};

Map<String, Object?> sponsor(int id, String name, {bool active = true}) => {
  'id': id,
  'name': name,
  'short_text': '',
  'logo_s': null,
  'tier_id': 1,
  'slots': ['map_banner'],
  'active': active,
  'archived': false,
  'visible_now': true,
  'start_at': null,
  'end_at': null,
  'products': [],
  'show_name': true,
};

final png = UploadFile(filename: 'logo.png', bytes: Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 1, 2, 3]), contentType: 'image/png');

ScriptedApi promoApi(Map<String, Object?> Function() data) => ScriptedApi((m, path, b) {
  if (path == '/api/admin/promo') return data();
  if (path == '/api/admin/promo/history') {
    return {
      'ok': true,
      'history': [
        {'id': 9, 'at': 1765000000, 'summary': '협찬사 추가: 가'},
      ],
    };
  }
  if (path == '/api/admin/promo/stats') {
    return {
      'ok': true,
      'stats': [
        {'slot': '미션 지도 하단', 'sponsor': '가', 'count': 12},
      ],
    };
  }
  if (path == '/api/admin/promo/preview') {
    return {
      'ok': true,
      'slots': {
        'map_banner': {
          'mode': 'sponsors',
          'items': [
            {'name': '가'},
          ],
        },
        'shop_top': {'mode': 'hidden'},
      },
    };
  }
  if (path == '/api/admin/promo/sponsors' && m == 'POST') return {'ok': true, 'id': 7};
  if (path == '/api/admin/phone_preview/ticket') return {'ok': true, 'url': '/admin/phone_preview?ticket=abc&path=%2F'};
  if (path.endsWith('.zip')) return {'__bytes': utf8zip, '__type': 'application/zip'};
  if (path.startsWith('/media/')) return null;
  return {'ok': true};
});

final utf8zip = [0x50, 0x4b, 0x05, 0x06, ...List.filled(18, 0)];

void main() {
  testWidgets('협찬사 0곳 기본 상태 · 이력 · 통계 · 미리보기 요약', (t) async {
    await bigView(t);
    final api = promoApi(promoData);
    await t.pumpWidget(hostScreen(const PromoScreen(), api));
    await t.pumpAndSettle();
    expect(find.text('협찬·홍보 관리'), findsOneWidget);
    expect(find.text('등록된 협찬사가 없습니다. (정상 기본 상태)'), findsOneWidget);
    expect(find.text('■ 전체 홍보 일괄 끄기'), findsOneWidget);
    expect(find.text('협찬사 추가: 가'), findsOneWidget);
    expect(find.text('12'), findsOneWidget);
    expect(find.text('협찬사 — 가'), findsOneWidget);
    expect(find.text('숨김'), findsWidgets);
    // 서버 limits 로 글자 수 제한
    expect(find.text('남은 글자 34 / 40'), findsOneWidget); // 행사명 '테스트 행사'(6자)
  });

  testWidgets('협찬사 추가: 이름·노출 위치·상품·로고 → POST 후 로고 업로드', (t) async {
    await bigView(t);
    var data = promoData();
    final api = promoApi(() => data);
    final pickers = FakePickers(image: png);
    await t.pumpWidget(hostScreen(const PromoScreen(), api, pickers: pickers));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('promo-add-sponsor')));
    await t.pumpAndSettle();
    expect(find.text('협찬사 추가'), findsOneWidget);
    expect(find.text('선물 상점 상단 (슬롯 꺼짐)'), findsOneWidget);
    await t.enterText(find.descendant(of: find.byKey(const Key('sp-name')), matching: find.byType(TextField)), '새 협찬');
    await t.tap(find.byKey(const Key('sp-slot-map_banner')));
    await t.tap(find.byKey(const Key('sp-prod-5')));
    await t.tap(find.byKey(const Key('sp-active')));
    await t.tap(find.byKey(const Key('sp-logo-pick')));
    await t.pumpAndSettle();
    expect(find.text('새 로고: logo.png (저장할 때 올립니다)'), findsOneWidget);
    data = promoData(sponsors: [sponsor(7, '새 협찬')]);
    await t.tap(find.byKey(const Key('sp-save')));
    await t.pumpAndSettle();
    final post = api.posts('/api/admin/promo/sponsors').single.json;
    expect(post['name'], '새 협찬');
    expect(post['slots'], ['map_banner']);
    expect(post['product_ids'], [5]);
    expect(post['active'], true);
    expect(post['show_name'], true);
    final up = api.posts('/api/admin/promo/sponsors/7/logo').single;
    expect(up.raw, contains('filename="logo.png"'));
    expect(up.raw, contains('Content-Type: image/png'));
    expect(find.byKey(const Key('sponsor-dialog')), findsNothing);
    expect(find.text('새 협찬'), findsOneWidget);
  });

  testWidgets('이름 없이 저장하면 서버 오류 창, 창은 그대로', (t) async {
    await bigView(t);
    final api = ScriptedApi((m, p, b) {
      if (p == '/api/admin/promo/sponsors') return {'ok': false, 'error': '협찬사 이름을 입력해 주세요.'};
      return promoApi(promoData).handler(m, p, b);
    });
    await t.pumpWidget(hostScreen(const PromoScreen(), api));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('promo-add-sponsor')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('sp-save')));
    await t.pumpAndSettle();
    expect(find.text('협찬사 이름을 입력해 주세요.'), findsOneWidget);
  });

  testWidgets('끌어서 순서 → order, 켜기/끄기, 보관(확인), 복제', (t) async {
    await bigView(t);
    final api = promoApi(() => promoData(sponsors: [sponsor(1, '가'), sponsor(2, '나', active: false), sponsor(3, '다')]));
    await t.pumpWidget(hostScreen(const PromoScreen(), api));
    await t.pumpAndSettle();
    final list = t.widget<ReorderableListView>(find.byKey(const Key('promo-sponsor-list')));
    list.onReorderItem!(0, 2);
    await t.pumpAndSettle();
    expect(api.posts('/api/admin/promo/sponsors/order').single.json['ids'], [2, 3, 1]);

    await t.tap(find.byKey(const Key('sponsor-toggle-2')));
    await t.pumpAndSettle();
    expect(api.posts('/api/admin/promo/sponsors/2').last.json, {'active': true});

    await t.tap(find.byKey(const Key('sponsor-archive-3')));
    await t.pumpAndSettle();
    expect(find.text('보관하면 화면에서 사라집니다. 연결된 상품·재고·교환 기록은 그대로 유지됩니다.'), findsOneWidget);
    await t.tap(find.byKey(const Key('confirm-ok')));
    await t.pumpAndSettle();
    expect(api.posts('/api/admin/promo/sponsors/3').last.json, {'archived': true});

    await t.tap(find.byKey(const Key('sponsor-dup-1')));
    await t.pumpAndSettle();
    expect(api.posts('/api/admin/promo/sponsors/1/duplicate'), hasLength(1));
  });

  testWidgets('일괄 끄기(확인) · 등급 저장 · 슬롯 저장 · 기본 정보 저장 · 이력 되돌리기', (t) async {
    await bigView(t, height: 3200);
    final api = promoApi(promoData);
    await t.pumpWidget(hostScreen(const PromoScreen(), api));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('promo-global-toggle')));
    await t.pumpAndSettle();
    expect(find.text('모든 학생 화면과 인쇄물의 홍보를 즉시 숨길까요?'), findsOneWidget);
    await t.tap(find.byKey(const Key('confirm-ok')));
    await t.pumpAndSettle();
    expect(api.posts('/api/admin/promo/settings').last.json, {'promo_global_off': true});

    await t.enterText(find.byKey(const Key('promo-new-tier')), '등급B');
    await t.tap(find.byKey(const Key('promo-tiers-save')));
    await t.pumpAndSettle();
    expect(api.posts('/api/admin/promo/tiers').single.json['tiers'], [
      {'id': 1, 'name': '등급A', 'archived': false},
      {'name': '등급B'},
    ]);

    await t.tap(find.byKey(const Key('slot-en-shop_top')));
    await t.enterText(find.byKey(const Key('slot-max-shop_top')), '4');
    await t.tap(find.byKey(const Key('slot-save-shop_top')));
    await t.pumpAndSettle();
    expect(api.posts('/api/admin/promo/slots/shop_top').single.json, {'enabled': true, 'max_items': 4, 'per_page': 1, 'rotate_sec': 0});

    await t.tap(find.byKey(const Key('promo-settings-save')));
    await t.pumpAndSettle();
    final s = api.posts('/api/admin/promo/settings').last.json;
    expect(s['event_name'], '테스트 행사');
    expect(s['promo_default_mode'], 'hidden');
    expect(s['promo_stats_enabled'], true);

    await t.tap(find.byKey(const Key('promo-restore-9')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('confirm-ok')));
    await t.pumpAndSettle();
    expect(api.posts('/api/admin/promo/history/9/restore'), hasLength(1));
  });

  testWidgets('학원 로고 업로드 · 내보내기 zip 저장 · 가져오기 zip(확인) · 폭별 미리보기 열기', (t) async {
    await bigView(t, height: 3200);
    final api = promoApi(promoData);
    final tmp = Directory.systemTemp.createTempSync('cg_promo_t');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final pickers = FakePickers(
      image: png,
      file: UploadFile(filename: 'promo.zip', bytes: Uint8List.fromList(utf8zip), contentType: 'application/zip'),
      saveTo: '${tmp.path}/out.zip',
    );
    await t.pumpWidget(hostScreen(const PromoScreen(), api, pickers: pickers));
    await t.pumpAndSettle();

    await t.tap(find.byKey(const Key('promo-logo-academy')));
    await t.pumpAndSettle();
    expect(api.posts('/api/admin/promo/settings/logo/academy').single.raw, contains('filename="logo.png"'));

    messengerKey.currentState?.removeCurrentSnackBar(); // runAsync 안에서 앞 토스트 닫기 애니메이션이 돌지 않게
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await t.tap(find.byKey(const Key('promo-export')));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pumpAndSettle();
    expect(pickers.saved.single, startsWith('promo_settings_'));
    expect(File('${tmp.path}/out.zip').readAsBytesSync(), utf8zip);

    await t.tap(find.byKey(const Key('promo-import')));
    await t.pumpAndSettle();
    expect(find.textContaining('현재 협찬사는 삭제하지 않고 "보관" 처리'), findsOneWidget);
    await t.tap(find.byKey(const Key('confirm-ok')));
    await t.pumpAndSettle();
    expect(api.posts('/api/admin/promo/import').single.raw, contains('filename="promo.zip"'));

    await t.tap(find.byKey(const Key('open-phone-preview')));
    await t.pumpAndSettle();
    expect(api.posts('/api/admin/phone_preview/ticket').single.json, {'path': '/static/admin/promo_preview.html'});
    expect(pickers.opened.single.toString(), startsWith('http://localhost:8080'));
    messengerKey.currentState?.clearSnackBars();
    await t.pumpAndSettle();
  });
}
