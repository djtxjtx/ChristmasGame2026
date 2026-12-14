/// 관리자 화면에서 지금 열린 메뉴 (legacy go(key) + localStorage xmas_admin_tab).
/// 다른 화면으로 이동하면서 값을 넘길 때(예: 도움 요청 → 학생 관리에서 이름 검색)는 [AdminNavState.arg] 를 쓴다.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

class AdminNavState {
  final String key;

  /// 이동하면서 넘긴 값 (예: {'search': '홍길동'}). 받는 화면이 한 번 읽는다.
  final Map<String, Object?> arg;
  const AdminNavState(this.key, [this.arg = const {}]);
}

final adminNavProvider = NotifierProvider<AdminNavNotifier, AdminNavState>(AdminNavNotifier.new);

class AdminNavNotifier extends Notifier<AdminNavState> {
  @override
  AdminNavState build() => AdminNavState(ref.read(prefsProvider).lastMenu ?? 'dash');

  void go(String key, [Map<String, Object?> arg = const {}]) {
    ref.read(prefsProvider).lastMenu = key;
    state = AdminNavState(key, arg);
  }
}
