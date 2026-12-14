/// 앱 전역 Riverpod provider 모음. 시작할 때(main.dart / 테스트) override 로 실제 값을 넣는다.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/api_client.dart';
import '../engine/power.dart';
import '../engine/server_engine.dart';
import 'app_options.dart';
import 'prefs.dart';

export 'admin_auth.dart';
export 'admin_badges.dart';
export 'admin_nav.dart';
export 'server_controller.dart';

/// 내장 서버 엔진 (실제: ServerEngine isolate, 테스트: 가짜)
final engineProvider = Provider<EngineApi>((ref) => throw UnimplementedError('engineProvider 를 override 하세요'));

/// 엔진 init 결과 (데이터 폴더·프로그램 폴더·포트 설정 등)
final engineInfoProvider = Provider<EngineInfo>((ref) => throw UnimplementedError('engineInfoProvider 를 override 하세요'));

final appOptionsProvider = Provider<AppOptions>((ref) => const AppOptions());

final powerProvider = Provider<PowerManager>((ref) => PowerManager.forPlatform());

final prefsProvider = Provider<AppPrefs>((ref) => AppPrefs.memory());

/// 자기 서버를 부르는 관리자 API 클라이언트. 포트는 ServerController 가 서버 시작 때 맞춘다.
final apiClientProvider = Provider<ApiClient>((ref) {
  final c = ApiClient();
  ref.onDispose(c.close);
  return c;
});
