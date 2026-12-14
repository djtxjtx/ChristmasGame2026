// 위젯 테스트: 운영 설정 · 랭킹 학년대 · 도움말 번역 (가짜 ApiClient)
import 'package:cg_teacher_desktop/src/screens/help_texts_screen.dart';
import 'package:cg_teacher_desktop/src/screens/operation_settings_screen.dart';
import 'package:cg_teacher_desktop/src/screens/rank_groups_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/scripted_api.dart';

Map<String, Object?> settings() => {
  'ok': true,
  'settings': {
    'mode': 'tour',
    'qr_enabled': true,
    'tag_token_in_url': false,
    'all_complete_bonus': 30,
    'max_pause_sec': 120,
    'allow_signup': true,
    'login_qr_enabled': true,
    'show_ranking_to_students': true,
    'ranking_size': 20,
    'duel_enabled': true,
    'duel_max_bet': 50,
    'duel_tap_seconds': 10,
    'crowd_free_max': 2,
    'crowd_busy_min': 6,
    'wifi_ssid': '',
    'wifi_password': '',
    'wifi_security': 'WPA',
    'wifi_hidden': false,
  },
};

ScriptedApi opApi() => ScriptedApi((m, p, b) {
  if (p == '/api/admin/settings' && m == 'GET') return settings();
  if (p == '/api/admin/final') {
    return {
      'ok': true,
      'event': {'grace_sec': 120},
    };
  }
  if (p == '/api/admin/phone_preview/ticket') return {'ok': true, 'url': '/admin/phone_preview?ticket=t1&path=${Uri.encodeQueryComponent('${b['path']}')}'};
  if (p.contains('.png')) return null;
  return {'ok': true};
});

Future<void> _enter(WidgetTester t, Key key, String text) async {
  final f = find.byKey(key);
  final tf = t.widget(f) is TextField ? f : find.descendant(of: f, matching: find.byType(TextField));
  await t.enterText(tf, text);
}

void main() {
  group('운영 설정', () {
    testWidgets('운영 모드·보상 저장 (legacy 키 그대로)', (t) async {
      await bigView(t, height: 3000);
      final api = opApi();
      await t.pumpWidget(hostScreen(const OperationSettingsScreen(), api));
      await t.pumpAndSettle();
      expect(find.text('운영 모드·보상'), findsOneWidget);
      await t.tap(find.byKey(const Key('op-mode')));
      await t.pumpAndSettle();
      await t.tap(find.text('자유 게임 모드 (지도에서 바로 시작)').last);
      await t.pumpAndSettle();
      await _enter(t, const Key('op-bonus'), '50');
      await t.tap(find.byKey(const Key('op-token')));
      await t.tap(find.byKey(const Key('op-mode-save')));
      await t.pumpAndSettle();
      final b = api.posts('/api/admin/settings').single.json;
      expect(b['mode'], 'free');
      expect(b['all_complete_bonus'], 50);
      expect(b['tag_token_in_url'], true);
      expect(b['max_pause_sec'], 120);
      expect(b['duel_max_bet'], 50);
      expect(b['duel_tap_seconds'], 10);
      expect(b.keys.toSet(), {
        'mode', 'qr_enabled', 'tag_token_in_url', 'all_complete_bonus', 'max_pause_sec', 'allow_signup', //
        'show_ranking_to_students', 'ranking_size', 'duel_enabled', 'duel_max_bet', 'duel_tap_seconds',
      });
    });

    testWidgets('로그인 QR 스위치는 바로 저장 · 혼잡도 기준 검사 · 보상 유예', (t) async {
      await bigView(t, height: 3000);
      final api = opApi();
      await t.pumpWidget(hostScreen(const OperationSettingsScreen(), api));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('roster-sw-login_qr_enabled')));
      await t.pumpAndSettle();
      expect(api.posts('/api/admin/settings').single.json, {'login_qr_enabled': false});
      expect(find.text('로그인 QR 사용 끔'), findsOneWidget);

      await _enter(t, const Key('op-crowd-free'), '6');
      await _enter(t, const Key('op-crowd-busy'), '6');
      await t.tap(find.byKey(const Key('op-crowd-save')));
      await t.pumpAndSettle();
      expect(find.text('붐빔 기준은 여유 기준보다 커야 합니다.'), findsOneWidget);
      expect(api.posts('/api/admin/settings'), hasLength(1));
      await _enter(t, const Key('op-crowd-busy'), '9');
      await t.tap(find.byKey(const Key('op-crowd-save')));
      await t.pumpAndSettle();
      expect(api.posts('/api/admin/settings').last.json, {'crowd_free_max': 6, 'crowd_busy_min': 9});

      expect(t.widget<TextField>(find.byKey(const Key('op-grace'))).controller!.text, '120');
      await _enter(t, const Key('op-grace'), '90');
      await t.tap(find.text('저장').last);
      await t.pumpAndSettle();
      expect(api.posts('/api/admin/event').single.json, {'action': 'grace', 'grace_sec': 90});
    });

    testWidgets('Wi-Fi 저장 → QR 표시 · 휴대폰 화면 미리보기 열기', (t) async {
      await bigView(t, height: 3000);
      var ssid = '';
      final pickers = FakePickers();
      final api = ScriptedApi((m, p, b) {
        if (p == '/api/admin/settings' && m == 'POST' && b.containsKey('wifi_ssid')) ssid = '${b['wifi_ssid']}';
        if (p == '/api/admin/settings' && m == 'GET') {
          final s = settings();
          (s['settings'] as Map)['wifi_ssid'] = ssid;
          return s;
        }
        return opApi().handler(m, p, b);
      });
      await t.pumpWidget(hostScreen(const OperationSettingsScreen(), api, pickers: pickers));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('wifi-qr')), findsNothing);
      await _enter(t, const Key('wifi-ssid'), 'Academy_2F');
      await _enter(t, const Key('wifi-password'), 'pw12345678');
      await t.tap(find.byKey(const Key('wifi-hidden')));
      await t.tap(find.byKey(const Key('wifi-save')));
      await t.pumpAndSettle();
      expect(api.posts('/api/admin/settings').single.json, {
        'wifi_ssid': 'Academy_2F',
        'wifi_password': 'pw12345678',
        'wifi_security': 'WPA',
        'wifi_hidden': true,
      });
      expect(find.byKey(const Key('wifi-qr')), findsOneWidget);

      await t.tap(find.byKey(const Key('open-phone-preview')));
      await t.pumpAndSettle();
      expect(api.posts('/api/admin/phone_preview/ticket').single.json, {'path': '/'});
      expect(pickers.opened.single.toString(), 'http://localhost:8080/admin/phone_preview?ticket=t1&path=%2F');
    });
  });

  group('랭킹 학년대', () {
    Map<String, Object?> groups() => {
      'ok': true,
      'grades': ['초1', '초2', '중1', '고1'],
      'groups': [
        {
          'key': 'b1',
          'name': '저학년',
          'grades': ['초1', '초2'],
        },
        {
          'key': 'b2',
          'name': '중등',
          'grades': ['중1'],
        },
      ],
      'board_mode': 'bands',
      'board_modes': [
        {'key': 'bands', 'name': '(가) 학년대별 나란히'},
        {'key': 'all', 'name': '(다) 전체 순위'},
      ],
    };

    testWidgets('한 학년은 한 학년대에만 · 남은 학년 안내 · 저장 본문', (t) async {
      await bigView(t);
      final api = ScriptedApi((m, p, b) {
        if (p == '/api/admin/rank_groups' && m == 'GET') return groups();
        if (p == '/api/admin/rank_groups') {
          return {
            'ok': true,
            'message': '랭킹 학년대를 저장했습니다.',
            'groups': [
              {'key': 'b1'},
              {'key': 'b2'},
              {'key': 'b3'},
            ],
          };
        }
        if (p == '/api/admin/rank_groups/stats') {
          return {
            'ok': true,
            'bands': [
              {'key': 'b1', 'name': '저학년', 'grades': ['초1', '초2'], 'count': 3, 'avg_done': 1.5, 'mission_total': 4, 'first': '김', 'first_ties': 0, 'first_coins': 40},
            ],
          };
        }
        return {'ok': true};
      });
      await t.pumpWidget(hostScreen(const RankGroupsScreen(), api));
      await t.pumpAndSettle();
      expect(find.text('어느 학년대에도 없는 학년(전체 순위에만 표시): 고1'), findsOneWidget);
      expect(find.text('김 · 🪙40'), findsOneWidget);
      // 중등에 초2 를 넣으면 저학년에서 빠진다
      await t.tap(find.byKey(const Key('rank-1-초2')));
      await t.pump();
      expect(t.widget<Checkbox>(find.byKey(const Key('rank-0-초2'))).value, isFalse);
      // 새 학년대 + 고1
      await t.tap(find.byKey(const Key('rank-add')));
      await t.pump();
      await t.enterText(find.byKey(const Key('rank-name-2')), '고등');
      await t.tap(find.byKey(const Key('rank-2-고1')));
      await t.pump();
      expect(find.text('모든 학년이 학년대에 연결되어 있습니다.'), findsOneWidget);
      await t.tap(find.byKey(const Key('rank-board-mode')));
      await t.pumpAndSettle();
      await t.tap(find.text('(다) 전체 순위').last);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('rank-groups-save')));
      await t.pumpAndSettle();
      expect(api.posts('/api/admin/rank_groups').single.json, {
        'board_mode': 'all',
        'groups': [
          {
            'key': 'b1',
            'name': '저학년',
            'grades': ['초1'],
          },
          {
            'key': 'b2',
            'name': '중등',
            'grades': ['초2', '중1'],
          },
          {
            'key': '',
            'name': '고등',
            'grades': ['고1'],
          },
        ],
      });
      expect(find.text('랭킹 학년대를 저장했습니다.'), findsOneWidget);
    });
  });

  group('도움말 번역', () {
    List<Map<String, Object?>> items({bool custom = false, String ru = 'Помощь!!'}) => [
      {'key': 'help_map', 'label': '미션 지도', 'icon': '🗺', 'ko': '지도 도움말', 'ru': ru, 'zh': '', 'custom': custom},
    ];

    testWidgets('편집·저장 · 글자 수 제한 · 비어 있음 안내 · 기본 번역으로', (t) async {
      await bigView(t);
      final api = ScriptedApi((m, p, b) {
        if (p == '/api/admin/help_texts' && m == 'GET') {
          return {
            'ok': true,
            'max': 10,
            'items': items(),
            'langs': [
              {'code': 'ko', 'name': '한국어'},
              {'code': 'ru', 'name': 'Русский'},
              {'code': 'zh', 'name': '中文'},
            ],
          };
        }
        if (b['reset'] == true) return {'ok': true, 'message': '기본 번역으로 되돌렸습니다.', 'items': items()};
        return {'ok': true, 'message': '도움말 번역을 저장했습니다.', 'items': items(custom: true, ru: 'Новый')};
      });
      await t.pumpWidget(hostScreen(const HelpTextsScreen(), api));
      await t.pumpAndSettle();
      expect(find.textContaining('원어민 교사 검수 필요'), findsOneWidget);
      expect(find.textContaining('(비어 있음 → 학생에게 한국어로 보임)', findRichText: true), findsOneWidget);
      expect(find.text('남은 글자 2 / 10'), findsOneWidget); // 'Помощь!!' 8자
      await t.enterText(find.byKey(const Key('help-help_map-ru')), 'Новый текст очень длинный');
      await t.pump();
      expect(t.widget<TextField>(find.byKey(const Key('help-help_map-ru'))).controller!.text, 'Новый текс'); // 10자에서 끊김
      await t.tap(find.byKey(const Key('help-texts-save')));
      await t.pumpAndSettle();
      expect(api.posts('/api/admin/help_texts').single.json, {
        'items': {
          'help_map': {'ko': '지도 도움말', 'ru': 'Новый текс', 'zh': ''},
        },
      });
      expect(find.text('관리자 수정값'), findsOneWidget);
      await t.tap(find.byKey(const Key('help-reset-help_map')));
      await t.pumpAndSettle();
      expect(find.text("'미션 지도' 항목을 기본 번역으로 되돌릴까요?"), findsOneWidget);
      await t.tap(find.byKey(const Key('confirm-ok')));
      await t.pumpAndSettle();
      expect(api.posts('/api/admin/help_texts').last.json, {'reset': true, 'key': 'help_map'});
      expect(find.text('관리자 수정값'), findsNothing);

      await t.tap(find.byKey(const Key('help-texts-reset')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirm-ok')));
      await t.pumpAndSettle();
      expect(api.posts('/api/admin/help_texts').last.json, {'reset': true});
    });
  });
}
