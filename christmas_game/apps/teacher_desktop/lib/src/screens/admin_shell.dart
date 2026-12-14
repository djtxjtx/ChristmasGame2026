/// 관리자 영역: 로그인 상태에 따라 [서버 꺼짐 안내 / 최초 설정 / 로그인 / 메뉴 셸].
/// 메뉴 셸 = 왼쪽 메뉴(배지: 🙋 도움 요청, 승인 대기 교환) + 오른쪽 화면 + 로그아웃.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import 'admin_login_screen.dart';
import 'admin_menu.dart';

class AdminArea extends ConsumerStatefulWidget {
  const AdminArea({super.key});
  @override
  ConsumerState<AdminArea> createState() => _AdminAreaState();
}

class _AdminAreaState extends ConsumerState<AdminArea> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (mounted && ref.read(adminAuthProvider).phase == AdminPhase.checking) ref.read(adminAuthProvider.notifier).check();
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(adminAuthProvider);
    ref.watch(adminBadgesProvider); // 로그인 중이면 도움 요청·승인 대기 조회 시작
    switch (auth.phase) {
      case AdminPhase.checking:
        return const Center(child: CircularProgressIndicator());
      case AdminPhase.serverOff:
        return const Center(key: Key('admin-server-off'), child: Text('서버가 꺼져 있습니다. [서버 상태]에서 서버를 시작하면 관리자 화면을 쓸 수 있습니다.'));
      case AdminPhase.setup:
      case AdminPhase.login:
        return AdminLoginScreen(state: auth);
      case AdminPhase.loggedIn:
        return const AdminShell();
    }
  }
}

class AdminShell extends ConsumerWidget {
  const AdminShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = ref.watch(adminNavProvider);
    final badges = ref.watch(adminBadgesProvider);
    final current = menuFor(nav.key);
    final idx = adminMenus.indexOf(current);
    Widget icon(AdminMenuEntry m) {
      final n = switch (m.key) {
        'dash' => badges.openCount,
        'orders' => badges.pendingOrders,
        _ => 0,
      };
      final i = Icon(m.icon);
      return n > 0 ? Badge(key: Key('badge-${m.key}'), label: Text(m.key == 'dash' ? '🙋$n' : '$n'), child: i) : i;
    }

    return Row(
      key: const Key('admin-shell'),
      children: [
        SizedBox(
          width: 230,
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  key: const Key('admin-nav'),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  children: [
                    for (var i = 0; i < adminMenus.length; i++)
                      ListTile(
                        dense: true,
                        selected: i == idx,
                        selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
                        leading: icon(adminMenus[i]),
                        title: Text(adminMenus[i].label, key: Key('nav-${adminMenus[i].key}')),
                        trailing: adminMenus[i].status == ScreenStatus.todo
                            ? Text('준비 중', style: TextStyle(fontSize: 10, color: Theme.of(context).hintColor))
                            : null,
                        onTap: () => ref.read(adminNavProvider.notifier).go(adminMenus[i].key),
                      ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Padding(
                padding: const EdgeInsets.all(8),
                child: OutlinedButton.icon(
                  key: const Key('admin-logout'),
                  onPressed: () => ref.read(adminAuthProvider.notifier).logout(),
                  icon: const Icon(Icons.logout, size: 18),
                  label: const Text('로그아웃'),
                ),
              ),
            ],
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: KeyedSubtree(key: ValueKey('screen-${current.key}'), child: current.builder()),
        ),
      ],
    );
  }
}
