/// 서버 상태 창의 상태·동작 (legacy app/main.py run_gui 의 start/stop/refresh/toggle_autostart).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../engine/server_engine.dart';
import 'providers.dart';

class ServerState {
  final bool running;
  final bool busy;
  final int port;
  final String baseUrl;
  final EngineStatus? status;
  final String restartMsg;
  final String? error;
  final bool sleepPrevented;
  final bool? onBattery;
  final bool autostart;

  const ServerState({
    this.running = false,
    this.busy = false,
    this.port = 8080,
    this.baseUrl = '',
    this.status,
    this.restartMsg = '',
    this.error,
    this.sleepPrevented = false,
    this.onBattery,
    this.autostart = false,
  });

  ServerState copyWith({
    bool? running,
    bool? busy,
    int? port,
    String? baseUrl,
    EngineStatus? status,
    String? restartMsg,
    String? Function()? error,
    bool? sleepPrevented,
    bool? Function()? onBattery,
    bool? autostart,
  }) => ServerState(
    running: running ?? this.running,
    busy: busy ?? this.busy,
    port: port ?? this.port,
    baseUrl: baseUrl ?? this.baseUrl,
    status: status ?? this.status,
    restartMsg: restartMsg ?? this.restartMsg,
    error: error != null ? error() : this.error,
    sleepPrevented: sleepPrevented ?? this.sleepPrevented,
    onBattery: onBattery != null ? onBattery() : this.onBattery,
    autostart: autostart ?? this.autostart,
  );

  /// 경고 줄 (legacy warn_var: IP 변경 · 배터리 · 태그 재기록)
  List<String> get warnings => [
    if (status != null && status!.ipWarning.isNotEmpty) '⚠ ${status!.ipWarning}',
    if (onBattery == true) '🔌 충전기를 연결하세요',
    if (status != null && status!.tagRewriteWarning.isNotEmpty) '🏷 ${status!.tagRewriteWarning}',
  ];
}

final serverControllerProvider = NotifierProvider<ServerController, ServerState>(ServerController.new);

class ServerController extends Notifier<ServerState> {
  Timer? _timer;
  StreamSubscription<String>? _sub;
  int _tick = 0;

  EngineApi get _engine => ref.read(engineProvider);

  @override
  ServerState build() {
    final info = ref.read(engineInfoProvider);
    final opts = ref.read(appOptionsProvider);
    _sub = _engine.restartEvents.listen((msg) {
      state = state.copyWith(restartMsg: msg);
      refresh();
    });
    // 상태 줄 5초마다 (legacy root.after(5000, refresh))
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
    ref.onDispose(() {
      _timer?.cancel();
      _sub?.cancel();
    });
    final power = ref.read(powerProvider);
    if (power.autostartSupported) {
      power.autostartEnabled().then((on) {
        if (ref.mounted) state = state.copyWith(autostart: on && info.autostartSetting);
      });
    }
    return ServerState(port: opts.port ?? info.portSetting);
  }

  /// [서버 시작]. 포트를 못 쓰면 error 에 안내 문구.
  Future<bool> start([int? port]) async {
    final p = port ?? state.port;
    if (p < 1 || p > 65535) {
      state = state.copyWith(error: () => '포트 번호가 올바르지 않습니다.');
      return false;
    }
    state = state.copyWith(busy: true, error: () => null);
    try {
      final actual = await _engine.start(p, host: ref.read(appOptionsProvider).host);
      ref.read(apiClientProvider).baseUrl = 'http://127.0.0.1:$actual';
      final sleep = await ref.read(powerProvider).preventSleep(); // 절전 방지(화면 꺼짐은 허용)
      state = state.copyWith(running: true, busy: false, port: actual, sleepPrevented: sleep);
      await refresh();
      ref.read(adminAuthProvider.notifier).check();
      return true;
    } on EngineException catch (e) {
      state = state.copyWith(busy: false, running: false, error: () => e.portBusy ? '포트 $p 를 사용할 수 없습니다. 다른 프로그램이 쓰고 있는지 확인하세요.\n$e' : '서버를 시작하지 못했습니다.\n$e');
      return false;
    }
  }

  /// [서버 중지]
  Future<void> stop() async {
    state = state.copyWith(busy: true);
    try {
      await _engine.stop();
    } finally {
      await ref.read(powerProvider).allowSleep(); // 절전 설정 원래대로
      state = ServerState(port: state.port, autostart: state.autostart, onBattery: state.onBattery);
      ref.read(adminAuthProvider.notifier).serverStopped();
    }
  }

  /// 상태 줄 새로 고침 (접속 휴대폰 수·마지막 요청·IP·경고·자동 재시작 알림)
  Future<void> refresh() async {
    if (!ref.mounted) return;
    try {
      final st = await _engine.status();
      if (!ref.mounted) return;
      state = state.copyWith(
        status: st,
        running: st.running,
        baseUrl: st.baseUrl,
        restartMsg: st.lastRestartMsg.isNotEmpty ? st.lastRestartMsg : state.restartMsg,
      );
      // 배터리는 30초마다만 (Windows powershell)
      if (_tick++ % 6 == 0) {
        final b = await ref.read(powerProvider).onBattery();
        if (ref.mounted) state = state.copyWith(onBattery: () => b);
      }
    } catch (_) {}
  }

  /// "Windows 시작 시 자동 실행" 체크 (legacy toggle_autostart)
  Future<String?> setAutostart(bool on) async {
    try {
      await ref.read(powerProvider).setAutostart(on);
      await _engine.setSetting('autostart_on_boot', on);
      state = state.copyWith(autostart: on);
      return null;
    } catch (e) {
      return '설정하지 못했습니다.\n$e';
    }
  }

  void setPortText(String text) {
    final p = int.tryParse(text.trim());
    if (p != null) state = state.copyWith(port: p);
  }

  /// 프로그램 종료 전: 서버 끄기 + 엔진 정리
  Future<void> shutdown() async {
    if (state.running) await stop();
    await _engine.dispose();
  }
}
