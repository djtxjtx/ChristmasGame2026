/// 화면별 위젯 테스트용: FakeBackend 에 경로별 가짜 응답을 더한다(공용 fakes.dart 는 고치지 않음).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

typedef Route = Map<String, Object?> Function(String method, String path, Map<String, Object?> body);

class RoutedBackend extends FakeBackend {
  /// 경로 앞부분(쿼리 제외) → 응답. 더 긴 접두어가 먼저.
  final Map<String, Route> routes = {};
  final List<(String, String, Map<String, Object?>)> bodies = [];

  RoutedBackend() : super(pwSet: true) {
    loggedIn = true;
  }

  void on(String prefix, Route r) => routes[prefix] = r;

  List<Map<String, Object?>> bodiesFor(String method, String path) => [for (final b in bodies) if (b.$1 == method && b.$2 == path) b.$3];

  @override
  Map<String, Object?> handle(String method, String path, Map<String, Object?> body) {
    if (loggedIn) {
      final bare = path.split('?').first;
      final keys = routes.keys.where((k) => bare == k || bare.startsWith(k)).toList()..sort((a, b) => b.length.compareTo(a.length));
      if (keys.isNotEmpty) {
        calls.add('$method $path');
        bodies.add((method, bare, body));
        return routes[keys.first]!(method, path, body);
      }
    }
    return super.handle(method, path, body);
  }
}

Future<void> bigView(WidgetTester t) async {
  t.view.physicalSize = const Size(1700, 1300);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

/// 앱 시작 → 관리자 탭 → (이미 로그인됨) → 메뉴 [key] 열기
Future<void> openMenu(WidgetTester t, RoutedBackend b, String key) async {
  await t.pumpWidget(fakeApp(b));
  await t.pump(const Duration(milliseconds: 400));
  await t.pump();
  await t.tap(find.byKey(const Key('tab-admin')));
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
  await t.tap(find.byKey(Key('nav-$key')));
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
  await t.pump(const Duration(milliseconds: 50));
}

/// 앱을 치워 화면의 주기 타이머를 멈춘다.
Future<void> closeApp(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 1));
}
