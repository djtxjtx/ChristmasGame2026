// 위젯 테스트: 미니게임 관리 · NFC 태그 관리 · 상품 · 학년·단계 (가짜 서버).
import 'dart:convert';
import 'dart:typed_data';

import 'package:cg_teacher_desktop/src/api/api_client.dart';
import 'package:cg_teacher_desktop/src/app.dart';
import 'package:cg_teacher_desktop/src/engine/server_engine.dart';
import 'package:cg_teacher_desktop/src/state/app_options.dart';
import 'package:cg_teacher_desktop/src/state/providers.dart';
import 'package:cg_teacher_desktop/src/widgets/emoji_atlas.dart';
import 'package:cg_teacher_desktop/src/widgets/file_pickers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fakes.dart';

/// 이 화면들의 API 를 흉내 내는 가짜 서버
class CatalogBackend extends FakeBackend {
  final List<(String, Map<String, Object?>)> posts = [];
  final List<String> uploads = []; // multipart 본문(글자로)
  bool hasRecords = true;
  bool tokenOn = false;

  List<Map<String, Object?>> games = [
    {
      'id': 'g_ok',
      'module': 'mod_ok',
      'name': '좋은 게임',
      'description': '',
      'howto': '',
      'hint': '',
      'icon_emoji': '🎄',
      'icon_url': null,
      'settings': {},
      'effective_settings': {
        'lv1': {'time_limit': 90},
        'lv2': {'time_limit': 80},
      },
      'coins_by_stars': [0, 10, 20, 30],
      'reward_limit': 1,
      'min_stars_complete': 1,
      'active': false,
      'archived': false,
      'paused': false,
      'max_concurrent': 0,
      'map_x': null,
      'map_y': null,
      'module_valid': true,
      'module_errors': [],
      'tags': ['GAME1'],
      'records': 3,
      'howto_cards': [
        {'icon': '👀', 'text': '불빛을 잘 봐요'},
        {'icon': '👆', 'gesture': 'tap', 'text': '같은 순서로 콕!', 'text_ru': 'Нажми', 'text_zh': '按'},
      ],
      'howto_cards_custom': false,
      'has_custom_settings': false,
    },
    {
      'id': 'g_bad',
      'module': 'mod_bad',
      'name': '검증 없는 게임',
      'icon_emoji': '🎁',
      'settings': {},
      'effective_settings': {},
      'coins_by_stars': [0, 1, 2, 3],
      'reward_limit': 0,
      'min_stars_complete': 0,
      'active': false,
      'archived': false,
      'module_valid': false,
      'module_errors': ['manifest.validation 이 없습니다'],
      'tags': [],
      'records': 0,
      'howto_cards': [],
    },
  ];

  final tags = <Map<String, Object?>>[
    {
      'code': 'GAME1',
      'name': '게임1',
      'kind': 'GAME',
      'game_id': 'g_ok',
      'game_active': false,
      'location': '',
      'active': true,
      'require_token': false,
      'url': 'http://192.168.0.10:8080/t/GAME1',
      'access_count': 2,
      'last_access_at': null,
      'verified_at': 1765700000,
      'verified_host': '192.168.0.10:8080',
      'setup_status': 'verified',
      'completed': 1,
      'visitors': 2,
    },
    {
      'code': 'JOIN',
      'name': '학생 회원가입',
      'kind': 'JOIN',
      'game_id': null,
      'location': '입구',
      'active': true,
      'require_token': false,
      'url': 'http://192.168.0.10:8080/t/JOIN',
      'access_count': 0,
      'verified_at': 1765700000,
      'setup_status': 'rewrite',
      'completed': null,
      'visitors': 0,
    },
  ];
  Map<String, Object?>? token;

  List<Map<String, Object?>> levels = [
    {
      'key': 'lv1',
      'name': '초등 1~2학년',
      'grades': ['초1', '초2'],
    },
    {
      'key': 'lv2',
      'name': '나머지',
      'grades': ['초3', '중1', '고1'],
    },
  ];

  CatalogBackend() : super(pwSet: true) {
    loggedIn = true;
  }

  Map<String, Object?> _tagStatus() => {
    'ok': true,
    'token': token,
    'base_url': 'http://192.168.0.10:8080',
    'presets': ['2층 라운지'],
    'progress': {'total': 2, 'verified': 1, 'rewrite': 1, 'unverified': 0},
  };

  @override
  Map<String, Object?> handle(String method, String path, Map<String, Object?> body) {
    if (method == 'POST') posts.add((path, body));
    final base = path.split('?').first;
    if (!loggedIn) return super.handle(method, path, body);
    switch ((method, base)) {
      case ('GET', '/api/admin/games'):
        return {
          'ok': true,
          'games': games,
          'difficulties': [
            {'key': 'lv1', 'label': 'LV1 초등'},
            {'key': 'lv2', 'label': 'LV2 중등'},
          ],
          'has_records': hasRecords,
        };
      case ('GET', '/api/admin/modules'):
        return {
          'ok': true,
          'modules': [
            {
              'module': 'mod_ok',
              'title': '좋은 모듈',
              'valid': true,
              'errors': [],
              'orientation': 'portrait',
              'settings_schema': {
                'time_limit': {'label': '제한 시간(초)', 'type': 'int', 'min': 30, 'max': 300},
              },
              'validation': {'max_score': 100, 'min_duration_sec': 5},
            },
            {
              'module': 'mod_bad',
              'title': '나쁜 모듈',
              'valid': false,
              'errors': ['manifest.validation 이 없습니다'],
              'orientation': 'portrait',
              'settings_schema': {},
            },
          ],
        };
      case ('POST', '/api/admin/games/g_bad/state'):
        return {'ok': false, 'error': '결과 검증 규칙이 없거나 모듈 설정이 올바르지 않아 활성화할 수 없습니다: manifest.validation 이 없습니다'};
      case ('POST', '/api/admin/games/g_ok/state'):
        if (hasRecords && body['confirm'] != true) return {'ok': false, 'need_confirm': true, 'message': '학생 기록이 있습니다.'};
        games[0]['active'] = body['active'] == true;
        return {'ok': true};
      case ('POST', '/api/admin/games/g_ok'):
        if (body.containsKey('howto_cards') && hasRecords && body['confirm'] != true) {
          return {'ok': true}; // 카드는 학생 기록 영향 없음
        }
        return {'ok': true};
      case ('GET', '/api/admin/tags'):
        return {'ok': true, 'tags': tags, 'base_url': 'http://192.168.0.10:8080', 'qr_enabled': false, 'token_in_url': tokenOn, 'activities': []};
      case ('POST', '/api/admin/tags'):
        tags.add({
          'code': '${body['code']}',
          'name': '${body['name']}',
          'kind': body['kind'],
          'game_id': body['game_id'],
          'active': true,
          'url': 'http://192.168.0.10:8080/t/${body['code']}',
          'setup_status': 'unverified',
          'visitors': 0,
          'access_count': 0,
        });
        return {'ok': true};
      case ('GET', '/api/admin/tag_setup/status'):
        return _tagStatus();
      case ('POST', '/api/admin/tag_setup/new'):
        token = {'url': 'http://192.168.0.10:8080/setup/abc', 'created_at': 1, 'expires_at': 1801, 'bound': false};
        return _tagStatus();
      case ('GET', '/api/admin/treasures'):
        return {
          'ok': true,
          'treasures': [],
          'new_cards': [],
          'in_ranking': true,
          'limits': {'found_msg': 40, 'hint': 60, 'name': 30, 'max_bonus': 500},
        };
      case ('GET', '/api/admin/products'):
        return {
          'ok': true,
          'products': [
            {'id': 1, 'name': '산타 연필', 'price': 30, 'stock': 10, 'reserved': 2, 'approved': 1, 'per_student_limit': 1, 'active': true, 'image': null},
          ],
          'sponsors': [],
        };
      case ('GET', '/api/admin/levels'):
        return {
          'ok': true,
          'levels': levels,
          'migration': {'games': 3, 'flagged_students': 0, 'backup': '/x/backups/before.db'},
          'grade_groups': [
            {
              'name': '초등',
              'grades': ['초1', '초2', '초3'],
            },
            {
              'name': '중등',
              'grades': ['중1'],
            },
            {
              'name': '고등',
              'grades': ['고1'],
            },
          ],
        };
      case ('GET', '/api/admin/settings'):
        return {
          'ok': true,
          'settings': {'level_down_coin_pct': 80, 'level_up_coin_pct': 100, 'allow_level_shift': true},
        };
    }
    return super.handle(method, path, body);
  }
}

const onePixelPng = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

class CatalogApi extends FakeApi {
  final CatalogBackend cb;
  CatalogApi(this.cb) : super(cb);
  @override
  Future<RawResponse> request(String method, String path, {Map<String, String>? headers, List<int>? body}) {
    if (path.contains('qr.png')) return Future.value(RawResponse(200, base64Decode(onePixelPng), const {'content-type': 'image/png'}));
    if ((headers?['Content-Type'] ?? '').startsWith('multipart/')) cb.uploads.add('$path\n${latin1.decode(body ?? const [], allowInvalid: true)}');
    return super.request(method, path, headers: headers, body: body);
  }
}

class TestPickers extends FilePickers {
  UploadFile? image;
  final List<Uri> opened = [];
  @override
  Future<UploadFile?> pickImage({String field = 'file'}) async => image;
  @override
  Future<bool> openUrl(Uri url) async {
    opened.add(url);
    return true;
  }
}

final pickers = TestPickers();

Widget _app(CatalogBackend b) => ProviderScope(
  overrides: [
    filePickersProvider.overrideWithValue(pickers),
    engineProvider.overrideWithValue(FakeEngine(b)),
    engineInfoProvider.overrideWithValue(const EngineInfo(dataDir: '/tmp/cg-test-data', programDir: '/tmp/cg-program')),
    appOptionsProvider.overrideWithValue(const AppOptions()),
    apiClientProvider.overrideWithValue(CatalogApi(b)),
    powerProvider.overrideWithValue(FakePower()),
  ],
  child: const TeacherApp(),
);

Future<void> _open(WidgetTester t, CatalogBackend b, String menu) async {
  t.view.physicalSize = const Size(1700, 1200);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(_app(b));
  await t.pump(const Duration(milliseconds: 400));
  await t.pump();
  await t.tap(find.byKey(const Key('tab-admin')));
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
  await t.tap(find.byKey(Key('nav-$menu')));
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
  await t.pump(const Duration(milliseconds: 400));
}

Finder _field(Key k) => find.descendant(of: find.byKey(k), matching: find.byType(TextField));

void main() {
  tearDown(() => pickers.image = null);

  test('이모지 아틀라스: 학생 웹 파일을 그대로 찾는다', () {
    final idx = loadEmojiIndexFromDirs(emojiDirCandidates(programDir: ''));
    expect(idx, isNotNull, reason: 'apps/student_web/assets/emoji 를 찾아야 한다');
    expect(idx!.picker, isNotEmpty);
    expect(idx.indexOf('🎄'), isNotNull);
    expect(idx.indexOf('⭐️'), idx.indexOf('⭐'));
    expect(idx.imageBytes, isNotNull);
  });

  testWidgets('미니게임: 목록·검증 오류·켜기(확인 창)·순서·수정(아이콘·카드)', (t) async {
    final b = CatalogBackend();
    await _open(t, b, 'games');
    expect(find.byKey(const Key('games-screen')), findsOneWidget);
    expect(find.text('좋은 게임'), findsOneWidget);
    expect(find.byKey(const Key('game-module-errors-g_bad')), findsOneWidget);

    // 검증 규칙 없는 모듈 → 서버 오류가 창으로
    await _tap(t, find.byKey(const Key('game-toggle-g_bad')));
    expect(find.textContaining('결과 검증 규칙이 없거나'), findsOneWidget);
    await t.tap(find.text('확인').last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));

    // 켜기 → need_confirm → 확인 → 활성
    await _tap(t, find.byKey(const Key('game-toggle-g_ok')));
    expect(find.textContaining('학생 기록이 있습니다.'), findsOneWidget);
    await _tap(t, find.byKey(const Key('confirm-ok')));
    expect(b.posts.where((p) => p.$1 == '/api/admin/games/g_ok/state' && p.$2['confirm'] == true), isNotEmpty);
    expect(find.text('활성'), findsWidgets);

    // 순서 ▼
    await _tap(t, find.byKey(const Key('game-down-g_ok')));
    final order = b.posts.lastWhere((p) => p.$1 == '/api/admin/games/order');
    expect(order.$2['ids'], ['g_bad', 'g_ok']);

    // 테스트 플레이 → 브라우저 주소
    await _tap(t, find.byKey(const Key('game-preview-g_ok')));
    await _tap(t, find.byKey(const Key('preview-lv2')));
    expect(pickers.opened.last.toString(), 'http://localhost:8080/play/g_ok?preview=1&difficulty=lv2');
    await _tap(t, find.text('닫기'));

    // 수정 창
    await _tap(t, find.byKey(const Key('game-edit-g_ok')));
    expect(find.byKey(const Key('game-edit-dialog')), findsOneWidget);
    expect(find.byKey(const Key('settings-table')), findsOneWidget);
    // 아이콘: 아틀라스에서 고르기
    await _tap(t, find.byKey(const Key('game-icon-pick')));
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const Key('emoji-picker')), findsOneWidget);
    await _tap(t, find.byKey(const Key('emoji-🎅')));
    // 카드 문구·번역 바꾸기
    await t.enterText(find.byKey(const Key('card-text-0')), '불빛 보기');
    await t.enterText(find.byKey(const Key('card-ru-0')), 'Смотри');
    await t.enterText(find.byKey(const Key('card-zh-0')), '看');
    await t.enterText(find.byKey(const Key('set-lv1-time_limit')), '120');
    await _tap(t, find.byKey(const Key('game-save')));
    final save = b.posts.lastWhere((p) => p.$1 == '/api/admin/games/g_ok');
    expect(save.$2['icon_emoji'], '🎅');
    final cards = (save.$2['howto_cards'] as List).cast<Map>();
    expect(cards[0], {'icon': '👀', 'text': '불빛 보기', 'text_ru': 'Смотри', 'text_zh': '看'});
    expect(cards[1]['gesture'], 'tap');
    expect(save.$2['settings'], {
      'lv1': {'time_limit': 120},
      'lv2': {},
    });
    expect(save.$2['coins_by_stars'], [0, 10, 20, 30]);
    expect(find.byKey(const Key('game-edit-dialog')), findsNothing);

    // 카드 기본값으로
    await _tap(t, find.byKey(const Key('game-edit-g_ok')));
    await _tap(t, find.byKey(const Key('card-reset')));
    await _tap(t, find.byKey(const Key('confirm-ok')));
    expect(b.posts.last.$2.containsKey('howto_cards') && b.posts.last.$2['howto_cards'] == null, isTrue);
  });

  testWidgets('NFC 태그: 표·기록 확인 열·재기록 필요만 보기·추가·등록 도우미 QR', (t) async {
    final b = CatalogBackend();
    await _open(t, b, 'tags');
    expect(find.byKey(const Key('tags-screen')), findsOneWidget);
    expect(find.byKey(const Key('tag-row-GAME1')), findsOneWidget);
    expect(find.text('✅ 기록 확인됨'), findsOneWidget);
    expect(find.text('⚠️ 주소 변경으로 재기록 필요'), findsOneWidget);
    expect(find.text('연결 게임 비활성'), findsOneWidget);
    expect(find.byKey(const Key('ts-progress')), findsOneWidget);
    expect(find.text('📊 2개 중 1개 확인됨 (50%)'), findsOneWidget);
    expect(find.byKey(const Key('ts-rewrite')), findsOneWidget);

    // 재기록 필요만 보기
    await _tap(t, find.byKey(const Key('tags-rewrite-only')));
    expect(find.byKey(const Key('tag-row-GAME1')), findsNothing);
    expect(find.byKey(const Key('tag-row-JOIN')), findsOneWidget);
    await _tap(t, find.byKey(const Key('tags-rewrite-only')));

    // 추가
    await t.enterText(find.byKey(const Key('tag-add-code')), 'GAME2');
    await t.enterText(find.byKey(const Key('tag-add-name')), '두 번째');
    await _tap(t, find.byKey(const Key('tag-add')));
    final add = b.posts.lastWhere((p) => p.$1 == '/api/admin/tags');
    expect(add.$2, {'code': 'GAME2', 'name': '두 번째', 'kind': 'GAME', 'game_id': null});
    expect(find.byKey(const Key('tag-row-GAME2')), findsOneWidget);

    // 토큰 필수: 토큰 포함이 꺼져 있으면 확인 창
    await _tap(t, find.byKey(const Key('tag-reqtoken-GAME1')));
    expect(find.textContaining('토큰 필수를 켜면'), findsOneWidget);
    await _tap(t, find.byKey(const Key('confirm-ok')));
    expect(b.posts.last.$2, {'require_token': true});

    // 등록 도우미 QR
    await t.drag(find.byKey(const Key('tags-screen')), const Offset(0, 6000));
    await t.pump();
    expect(find.byKey(const Key('ts-qr')), findsNothing);
    await _tap(t, find.byKey(const Key('ts-start')));
    expect(find.byKey(const Key('ts-qr')), findsOneWidget);
    expect(find.byKey(const Key('ts-waiting')), findsOneWidget);
  });

  testWidgets('상품: 사진(PNG) 올리며 등록, SVG 는 막힘, 비활성화', (t) async {
    final b = CatalogBackend();
    await _open(t, b, 'products');
    expect(find.text('산타 연필'), findsOneWidget);
    expect(find.text('8'), findsOneWidget); // 신청 가능 = 재고 - 예약

    await _tap(t, find.byKey(const Key('product-new')));
    // SVG 는 고르기 단계에서 막힌다
    pickers.image = UploadFile(filename: 'logo.svg', bytes: Uint8List.fromList(utf8.encode('<svg/>')), contentType: 'image/svg+xml');
    await _tap(t, find.byKey(const Key('product-photo')));
    expect(find.byKey(const Key('product-photo-name')), findsNothing);
    // 5MB 초과도
    pickers.image = UploadFile(filename: 'big.png', bytes: Uint8List(5 * 1024 * 1024 + 1), contentType: 'image/png');
    await _tap(t, find.byKey(const Key('product-photo')));
    expect(find.byKey(const Key('product-photo-name')), findsNothing);
    pickers.image = UploadFile(filename: 'gift.png', bytes: Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]), contentType: 'image/png');
    await _tap(t, find.byKey(const Key('product-photo')));
    expect(find.byKey(const Key('product-photo-name')), findsOneWidget);
    await t.enterText(_field(const Key('product-name')), '눈사람 지우개');
    await t.enterText(find.byKey(const Key('product-price')), '40');
    await t.enterText(find.byKey(const Key('product-stock')), '7');
    await t.enterText(find.byKey(const Key('product-limit')), '2');
    await _tap(t, find.byKey(const Key('product-save')));
    expect(b.uploads, hasLength(1));
    final up = b.uploads.single;
    expect(up, startsWith('/api/admin/products\n'));
    expect(up, contains('filename="gift.png"'));
    expect(up, contains('name="price"\r\n\r\n40'));
    expect(up, contains('name="stock"\r\n\r\n7'));
    expect(up, contains('name="per_student_limit"\r\n\r\n2'));
    expect(find.byKey(const Key('product-dialog')), findsNothing);

    await _tap(t, find.byKey(const Key('product-active-1')));
    expect(b.posts.last.$1, '/api/admin/products/1');
    expect(b.posts.last.$2, {'active': false});
  });

  testWidgets('학년·단계: 학년을 다른 단계로 옮기고 저장(+쉽게/어렵게 설정)', (t) async {
    final b = CatalogBackend();
    await _open(t, b, 'levels');
    expect(find.byKey(const Key('levels-table')), findsOneWidget);
    expect(find.textContaining('6단계 데이터 옮기기 완료: 게임 설정 3개'), findsOneWidget);
    // 초3 을 lv1 로 (lv2 에서 빠진다)
    await _tap(t, find.byKey(const Key('grade-lv1-초3')));
    expect(t.widget<FilterChip>(find.byKey(const Key('grade-lv2-초3'))).selected, isFalse);
    await t.enterText(find.byKey(const Key('level-name-lv1')), '초등 저학년');
    await t.enterText(find.byKey(const Key('level-up-pct')), '120');
    await _tap(t, find.byKey(const Key('levels-save')));
    final lv = b.posts.firstWhere((p) => p.$1 == '/api/admin/levels');
    expect(lv.$2['levels'], [
      {
        'key': 'lv1',
        'name': '초등 저학년',
        'grades': ['초1', '초2', '초3'],
      },
      {
        'key': 'lv2',
        'name': '나머지',
        'grades': ['중1', '고1'],
      },
    ]);
    final st = b.posts.firstWhere((p) => p.$1 == '/api/admin/settings');
    expect(st.$2, {'level_down_coin_pct': 80, 'level_up_coin_pct': 120, 'allow_level_shift': true});
  });
}
