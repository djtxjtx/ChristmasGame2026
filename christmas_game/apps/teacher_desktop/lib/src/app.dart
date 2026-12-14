/// 앱 조립: 엔진 isolate 띄우기 → init → ProviderScope → 창(서버 상태 / 관리자).
library;

import 'dart:ui' show AppExitResponse;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'engine/program_dir.dart';
import 'engine/server_engine.dart';
import 'screens/admin_shell.dart';
import 'screens/server_status_screen.dart';
import 'state/app_options.dart';
import 'state/prefs.dart';
import 'state/providers.dart';
import 'widgets/confirm_dialog.dart';
import 'widgets/toast.dart';

/// 실제 엔진으로 앱 위젯을 만든다 (main.dart · 통합 테스트).
Future<Widget> buildTeacherApp(AppOptions opts) async {
  final engine = await ServerEngine.spawn();
  final EngineInfo info;
  try {
    info = await engine.init(
      dataDir: opts.dataDir,
      programDir: resolveProgramDir(explicit: opts.programDir),
      env: opts.env,
    );
  } catch (e) {
    await engine.dispose();
    return StartupErrorApp(message: '$e');
  }
  return ProviderScope(
    overrides: [
      engineProvider.overrideWithValue(engine),
      engineInfoProvider.overrideWithValue(info),
      appOptionsProvider.overrideWithValue(opts),
      prefsProvider.overrideWithValue(AppPrefs.load(info.dataDir)),
    ],
    child: const TeacherApp(),
  );
}

ThemeData _theme() {
  final base = ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1B6B33)),
    useMaterial3: true,
    visualDensity: VisualDensity.compact,
  );
  return base.copyWith(scaffoldBackgroundColor: const Color(0xFFF6F7F5));
}

class TeacherApp extends StatelessWidget {
  const TeacherApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '크리스마스 미션 게임 서버 (교사용)',
    debugShowCheckedModeBanner: false,
    scaffoldMessengerKey: messengerKey,
    theme: _theme(),
    home: const RootScreen(),
  );
}

/// 엔진을 시작하지 못했을 때(예: 데이터 폴더 권한, DB 손상)
class StartupErrorApp extends StatelessWidget {
  final String message;
  const StartupErrorApp({super.key, required this.message});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: Padding(padding: const EdgeInsets.all(24), child: SelectableText('서버를 준비하지 못했습니다.\n데이터 폴더 권한과 디스크 공간을 확인하세요.\n\n$message')),
    ),
  );
}

class RootScreen extends ConsumerStatefulWidget {
  const RootScreen({super.key});
  @override
  ConsumerState<RootScreen> createState() => _RootScreenState();
}

class _RootScreenState extends ConsumerState<RootScreen> {
  int _tab = 0; // 0 서버 상태, 1 관리자
  late final AppLifecycleListener _life;
  bool _exiting = false;

  @override
  void initState() {
    super.initState();
    _life = AppLifecycleListener(onExitRequested: _onExitRequested);
    if (ref.read(appOptionsProvider).autoStartServer) {
      // 실행하면 바로 서버 시작 (legacy root.after(300, start))
      Future.delayed(const Duration(milliseconds: 300), () {
        if (mounted) ref.read(serverControllerProvider.notifier).start();
      });
    }
  }

  @override
  void dispose() {
    _life.dispose();
    super.dispose();
  }

  /// 창 닫기: 서버가 켜져 있으면 확인 (legacy on_close)
  Future<AppExitResponse> _onExitRequested() async {
    if (_exiting) return AppExitResponse.exit;
    final running = ref.read(serverControllerProvider).running;
    if (running && !await confirmDialog(context, title: '종료', message: '서버를 끄고 프로그램을 종료할까요? 학생들은 더 이상 접속할 수 없습니다.', confirmLabel: '종료', danger: true)) {
      return AppExitResponse.cancel;
    }
    _exiting = true;
    await ref.read(serverControllerProvider.notifier).shutdown();
    return AppExitResponse.exit;
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(serverControllerProvider);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            const Text('🎄 크리스마스 미션 — 교사용', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(width: 24),
            SegmentedButton<int>(
              key: const Key('root-tabs'),
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: 0,
                  label: Text('서버 상태', key: Key('tab-server')),
                  icon: Icon(Icons.dns_outlined),
                ),
                ButtonSegment(
                  value: 1,
                  label: Text('관리자', key: Key('tab-admin')),
                  icon: Icon(Icons.admin_panel_settings_outlined),
                ),
              ],
              selected: {_tab},
              onSelectionChanged: (v) => setState(() => _tab = v.first),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Row(
              children: [
                Icon(Icons.circle, size: 12, color: s.running ? const Color(0xFF00AA55) : Colors.grey),
                const SizedBox(width: 6),
                Text(s.running ? '실행 중 · 포트 ${s.port}' : '꺼짐'),
              ],
            ),
          ),
        ],
      ),
      body: IndexedStack(
        index: _tab,
        children: [
          ServerStatusScreen(onOpenAdmin: () => setState(() => _tab = 1)),
          // 관리자 영역은 열었을 때만 만든다(로그인 확인·조회 시작)
          _tab == 1 ? const AdminArea() : const SizedBox.shrink(),
        ],
      ),
    );
  }
}
