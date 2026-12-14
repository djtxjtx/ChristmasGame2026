/// 위젯 테스트용 가짜 엔진·가짜 서버 (isolate·SQLite·소켓 없이 화면만 확인).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cg_teacher_desktop/src/api/api_client.dart';
import 'package:cg_teacher_desktop/src/engine/power.dart';
import 'package:cg_teacher_desktop/src/engine/server_engine.dart';
import 'package:cg_teacher_desktop/src/state/app_options.dart';
import 'package:cg_teacher_desktop/src/state/providers.dart';
import 'package:cg_teacher_desktop/src/app.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

/// 가짜 서버 상태 (엔진과 API 가 함께 본다)
class FakeBackend {
  bool pwSet;
  String password;
  bool loggedIn = false;
  int pendingOrders;
  List<Map<String, Object?>> helpOpen;
  final List<String> calls = [];

  FakeBackend({this.pwSet = false, this.password = 'secret1', this.pendingOrders = 0, this.helpOpen = const []});

  Map<String, Object?> handle(String method, String path, Map<String, Object?> body) {
    calls.add('$method $path');
    Map<String, Object?> need() => {'ok': false, 'error': '관리자 로그인이 필요합니다.', 'admin_login': true};
    if (path == '/api/admin/setup') {
      if (pwSet) return {'ok': false, 'error': '이미 설정되었습니다.'};
      if ('${body['password']}'.length < 6) return {'ok': false, 'error': '관리자 비밀번호는 6자 이상으로 정해 주세요.'};
      pwSet = true;
      password = '${body['password']}';
      loggedIn = true;
      return {'ok': true};
    }
    if (path == '/api/admin/login') {
      if (body['password'] != password) return {'ok': false, 'error': '비밀번호가 맞지 않습니다.'};
      loggedIn = true;
      return {'ok': true};
    }
    if (path == '/api/admin/logout') {
      loggedIn = false;
      return {'ok': true};
    }
    if (!loggedIn) return need();
    if (path.startsWith('/api/admin/helpreq')) {
      return {'ok': true, 'open': helpOpen, 'open_count': helpOpen.length, 'history': [], 'latest_id': helpOpen.length, 'now': 1};
    }
    if (path.startsWith('/api/admin/orders')) {
      return {
        'ok': true,
        'orders': List.generate(pendingOrders, (i) => {'id': i}),
      };
    }
    if (path == '/api/admin/dashboard') return dashboard();
    if (path == '/api/admin/announce') {
      return {
        'ok': true,
        'bands': [],
        'quick': ['줄 서 주세요'],
        'live': [],
        'history': [],
      };
    }
    if (path == '/api/admin/rank_groups/stats') return {'ok': true, 'bands': [], 'board_mode_label': '전체'};
    if (path == '/api/admin/final') {
      return {
        'ok': true,
        'event': {'grace_sec': 120},
        'certificate': {},
        'bands': [],
        'awards': {'ready': false},
        'final': null,
      };
    }
    return {'ok': true};
  }

  Map<String, Object?> dashboard() => {
    'ok': true,
    'online': 3,
    'total_students': 7,
    'mission_total': 2,
    'completion_rate': 50,
    'all_complete_students': 1,
    'pending_orders': pendingOrders,
    'unpicked_orders': 0,
    'unpicked_alert': false,
    'mode_label': 'NFC 미션 투어',
    'event': {'status': 'running', 'elapsed_sec': 3700, 'shop_open': true},
    'final': null,
    'games': [],
    'tags': [],
    'treasures': [],
    'notices': [],
    'crowd_warnings': [],
    'tag_setup': {'rewrite': 0},
    'promo': {'active_sponsors': 0, 'slots': [], 'default_mode': '숨김', 'global_off': false},
  };
}

class FakeApi extends ApiClient {
  final FakeBackend b;
  FakeApi(this.b);

  @override
  Future<RawResponse> request(String method, String path, {Map<String, String>? headers, List<int>? body}) async {
    Map<String, Object?> json = {};
    if (body != null && body.isNotEmpty && (headers?['Content-Type'] ?? '').contains('json')) {
      json = (jsonDecode(utf8.decode(body)) as Map).cast<String, Object?>();
    }
    final r = b.handle(method, path, json);
    final status = r['admin_login'] == true ? 401 : (r['ok'] == true ? 200 : 400);
    return RawResponse(status, Uint8List.fromList(utf8.encode(jsonEncode(r))), {'content-type': 'application/json'});
  }
}

class FakeEngine implements EngineApi {
  final FakeBackend b;
  bool running = false;
  int port = 8080;
  int crashes = 0;
  final _events = StreamController<String>.broadcast();
  FakeEngine(this.b);

  @override
  Future<EngineInfo> init({String? dataDir, String? programDir, Map<String, String>? env}) async =>
      const EngineInfo(dataDir: '/tmp/cg-test-data', programDir: '/tmp/cg-program');
  @override
  Future<int> start(int port, {String host = '0.0.0.0'}) async {
    running = true;
    this.port = port;
    return port;
  }

  @override
  Future<void> stop() async => running = false;
  @override
  Future<EngineStatus> status() async =>
      EngineStatus(running: running, port: port, baseUrl: 'http://192.168.0.10:$port', lanIps: const ['192.168.0.10'], serverIp: '192.168.0.10');
  @override
  Future<void> setSetting(String key, Object? value) async {}
  @override
  Future<bool> adminPasswordSet() async => b.pwSet;
  @override
  Future<String?> backupNow() async => null;
  @override
  Future<void> simulateCrash() async {
    crashes++;
    _events.add('서버를 자동으로 다시 시작했습니다(테스트)');
  }

  @override
  Stream<String> get restartEvents => _events.stream;
  @override
  Future<void> dispose() async {}
}

class FakePower implements PowerManager {
  @override
  Future<bool> preventSleep() async => true;
  @override
  Future<void> allowSleep() async {}
  @override
  Future<bool?> onBattery() async => null;
  @override
  bool get autostartSupported => false;
  @override
  Future<bool> autostartEnabled() async => false;
  @override
  Future<void> setAutostart(bool on) async {}
  @override
  String describe(bool active) => active ? '절전 방지 켜짐' : '절전 방지 꺼짐';
}

/// 가짜로 채운 앱 위젯.
Widget fakeApp(FakeBackend b, {FakeEngine? engine, bool autoStart = true}) {
  final e = engine ?? FakeEngine(b);
  return ProviderScope(
    overrides: [
      engineProvider.overrideWithValue(e),
      engineInfoProvider.overrideWithValue(const EngineInfo(dataDir: '/tmp/cg-test-data', programDir: '/tmp/cg-program')),
      appOptionsProvider.overrideWithValue(AppOptions(autoStartServer: autoStart)),
      apiClientProvider.overrideWithValue(FakeApi(b)),
      powerProvider.overrideWithValue(FakePower()),
    ],
    child: const TeacherApp(),
  );
}
