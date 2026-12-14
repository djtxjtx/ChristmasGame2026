/// 관리자 로그인 상태 (legacy /admin 의 mode: setup / login / 관리자 화면).
///
/// - 비밀번호가 아직 없으면 **최초 설정** 화면(서버 컴퓨터에서만 — 앱은 localhost 로 접속하므로 항상 가능).
/// - 로그인·설정은 브라우저와 같은 `/api/admin/setup`, `/api/admin/login` 을 HTTP 로 부른다(쿠키·실패 제한 같음).
/// - 이후 아무 API 가 `admin_login: true`(401)를 주면 로그인 화면으로 돌아간다.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

enum AdminPhase { checking, serverOff, setup, login, loggedIn }

class AdminAuthState {
  final AdminPhase phase;
  final bool busy;
  final String? error;
  const AdminAuthState(this.phase, {this.busy = false, this.error});
}

final adminAuthProvider = NotifierProvider<AdminAuthNotifier, AdminAuthState>(AdminAuthNotifier.new);

class AdminAuthNotifier extends Notifier<AdminAuthState> {
  @override
  AdminAuthState build() {
    final api = ref.read(apiClientProvider);
    api.onAdminLoginRequired = () {
      if (ref.mounted && state.phase == AdminPhase.loggedIn) state = const AdminAuthState(AdminPhase.login, error: '관리자 로그인이 필요합니다.');
    };
    return const AdminAuthState(AdminPhase.checking);
  }

  /// 서버 상태·비밀번호 유무·세션을 확인해 화면을 정한다.
  Future<void> check() async {
    final running = ref.read(serverControllerProvider).running;
    if (!running) {
      state = const AdminAuthState(AdminPhase.serverOff);
      return;
    }
    try {
      final pwSet = await ref.read(engineProvider).adminPasswordSet();
      if (!ref.mounted) return;
      if (!pwSet) {
        state = const AdminAuthState(AdminPhase.setup);
        return;
      }
      final r = await ref.read(apiClientProvider).get('/api/admin/network');
      if (!ref.mounted) return;
      state = AdminAuthState(r.ok ? AdminPhase.loggedIn : AdminPhase.login);
    } catch (e) {
      state = AdminAuthState(AdminPhase.login, error: '$e');
    }
  }

  void serverStopped() => state = const AdminAuthState(AdminPhase.serverOff);

  /// 최초 관리자 비밀번호 설정 (6자 이상, 두 번 입력)
  Future<bool> setup(String pw, String pw2) async {
    if (pw != pw2) {
      state = const AdminAuthState(AdminPhase.setup, error: '두 비밀번호가 다릅니다.');
      return false;
    }
    state = const AdminAuthState(AdminPhase.setup, busy: true);
    final r = await ref.read(apiClientProvider).post('/api/admin/setup', {'password': pw});
    state = r.ok ? const AdminAuthState(AdminPhase.loggedIn) : AdminAuthState(AdminPhase.setup, error: r.error ?? '실패');
    return r.ok;
  }

  Future<bool> login(String pw) async {
    state = const AdminAuthState(AdminPhase.login, busy: true);
    final r = await ref.read(apiClientProvider).post('/api/admin/login', {'password': pw});
    state = r.ok ? const AdminAuthState(AdminPhase.loggedIn) : AdminAuthState(AdminPhase.login, error: r.error ?? '실패');
    return r.ok;
  }

  Future<void> logout() async {
    await ref.read(apiClientProvider).post('/api/admin/logout', {});
    ref.read(apiClientProvider).clearCookies();
    state = const AdminAuthState(AdminPhase.login);
  }
}
