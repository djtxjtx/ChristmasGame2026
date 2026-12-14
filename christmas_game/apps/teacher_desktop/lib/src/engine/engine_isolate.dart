/// 내장 서버 엔진 — **백그라운드 isolate 쪽** 코드.
///
/// 왜 별도 isolate 인가:
/// - 서버(packages/server)는 SQLite 를 **동기 호출**(sqlite3 FFI)로 쓰고, 백업(`VACUUM INTO`)·엑셀/zip 만들기처럼
///   수백 ms 걸리는 동기 작업이 있다. 같은 isolate 에 두면 그동안 화면이 멈추고, 반대로 화면이 바쁠 때(큰 표 그리기,
///   파일 저장 창) 학생 휴대폰 요청이 늦어진다. isolate 를 나누면 서로 막지 않는다.
/// - 서버 코드는 전역 상태(Config.instance, DB 연결, 세션 키, 테스트 시계)를 쓴다. isolate 는 전역 변수를 따로 가지므로
///   서버 전역 상태가 화면 쪽과 섞이지 않는다(화면은 서버를 HTTP 로만 쓴다 — 보안 규칙이 브라우저와 같다).
/// - 대신 화면 ↔ 엔진은 [SendPort] 메시지(Map)로만 이야기한다. 명령 목록은 [EngineCommands].
///
/// 절전 방지(Windows SetThreadExecutionState)는 **스레드 단위** 설정이라, OS 스레드가 고정된 화면(메인) isolate 에서
/// 부른다(lib/src/engine/power.dart). 엔진 isolate 는 Dart 스레드 풀에서 스레드가 바뀔 수 있기 때문이다.
// cg_server 는 공개 라이브러리 없이 lib/src 만 있다(bin/server.dart 도 같은 방식). 서버 패키지는 고치지 않는다.
// ignore_for_file: implementation_imports
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:cg_server/src/bootstrap.dart' as bootstrap;
import 'package:cg_server/src/clock.dart' as clock;
import 'package:cg_server/src/config.dart' as config;
import 'package:cg_server/src/db.dart' as db;
import 'package:cg_server/src/final_results.dart' as final_results;
import 'package:cg_server/src/netinfo.dart' as netinfo;
import 'package:cg_server/src/play.dart' as play;
import 'package:cg_server/src/server.dart' as server;
import 'package:cg_server/src/supervisor.dart' as supervisor;
import 'package:cg_server/src/tag_setup.dart' as tag_setup;
import 'package:cg_server/src/web.dart' show App;

/// 엔진 명령 이름 (화면 → 엔진). 응답은 `{'id', 'ok', 'result' | 'error', 'socket'}`.
abstract final class EngineCommands {
  /// args: dataDir?, programDir?, env? → 결과: [EngineInfo] Map
  static const init = 'init';

  /// args: port, host → {port, base_url}. 포트를 못 쓰면 error + socket=true
  static const start = 'start';
  static const stop = 'stop';

  /// → 상태 요약 Map (EngineStatus.fromMap)
  static const status = 'status';

  /// args: key, value → DB 설정 저장 (autostart_on_boot 처럼 화면 전용 설정만)
  static const setSetting = 'setSetting';

  /// → {pw_set: bool}
  static const adminState = 'adminState';

  /// 지금 DB 백업(backups/auto) → {path}
  static const backupNow = 'backupNow';

  /// 자동 재시작 확인용: HTTP 서버를 강제로 닫는다(감시자가 3초 안에 다시 띄운다). 테스트·점검용.
  static const simulateCrash = 'simulateCrash';
  static const shutdown = 'shutdown';
}

/// 엔진 → 화면 이벤트. `{'event': 'restart', 'message': ...}`
abstract final class EngineEvents {
  static const restart = 'restart';
  static const log = 'log';
}

/// isolate 진입점. args = [화면 쪽 SendPort]
Future<void> engineIsolateMain(List<Object?> args) async {
  final toUi = args[0] as SendPort;
  final inbox = ReceivePort();
  toUi.send(inbox.sendPort);
  final engine = _Engine(toUi);
  await for (final raw in inbox) {
    final m = raw as Map;
    final id = m['id'];
    final cmd = m['cmd'] as String;
    final a = (m['args'] as Map?)?.cast<String, Object?>() ?? const <String, Object?>{};
    try {
      final r = await engine.handle(cmd, a);
      toUi.send({'id': id, 'ok': true, 'result': r});
    } catch (e, st) {
      toUi.send({'id': id, 'ok': false, 'error': e.toString(), 'socket': e is SocketException, 'stack': '$st'});
    }
    if (cmd == EngineCommands.shutdown) {
      inbox.close();
    }
  }
}

class _Engine {
  final SendPort toUi;
  _Engine(this.toUi);

  bool _inited = false;
  App? _app;
  supervisor.ServerSupervisor? _sup;
  supervisor.AutoBackup? _backup;
  Timer? _housekeeping;
  String? _lastBackupPath;
  double? _lastBackupAt;
  double? _startedAt;

  void _event(String kind, String message) {
    try {
      toUi.send({'event': kind, 'message': message});
    } catch (_) {}
  }

  Future<Object?> handle(String cmd, Map<String, Object?> a) async {
    switch (cmd) {
      case EngineCommands.init:
        return _init(a);
      case EngineCommands.start:
        return _start((a['port'] as num).toInt(), (a['host'] as String?) ?? '0.0.0.0');
      case EngineCommands.stop:
        await _stop();
        return null;
      case EngineCommands.status:
        return _status();
      case EngineCommands.setSetting:
        _requireInit();
        db.setSetting(a['key'] as String, a['value']);
        return null;
      case EngineCommands.adminState:
        _requireInit();
        final h = db.getSetting('admin_pw_hash');
        return {'pw_set': h is String && h.isNotEmpty};
      case EngineCommands.backupNow:
        _requireInit();
        final b = _backup ?? supervisor.AutoBackup();
        final path = b.backupNow();
        if (path != null) {
          _lastBackupPath = path;
          _lastBackupAt = clock.wallNow();
        }
        return {'path': path};
      case EngineCommands.simulateCrash:
        final s = _sup?.srv;
        if (s == null) throw StateError('서버가 실행 중이 아닙니다.');
        final port = s.port;
        await s.close(); // onDone → dead → 감시자가 같은 포트로 다시 띄움
        return {'closed_port': port};
      case EngineCommands.shutdown:
        await _stop();
        return null;
    }
    throw ArgumentError('알 수 없는 엔진 명령: $cmd');
  }

  void _requireInit() {
    if (!_inited) throw StateError('엔진 init 전입니다.');
  }

  Future<Map<String, Object?>> _init(Map<String, Object?> a) async {
    if (!_inited) {
      final env = (a['env'] as Map?)?.cast<String, String>();
      config.Config.init(dataDir: a['dataDir'] as String?, programDir: a['programDir'] as String?, env: env == null ? null : {...Platform.environment, ...env});
      bootstrap.initAll(backup: true); // 시작 백업 → 스키마 → 기본값 → 마이그레이션 (Python run_gui 와 같음)
      await netinfo.refreshLanIps();
      _inited = true;
    }
    final cfg = config.Config.instance;
    final autostartSetting = db.getSetting('autostart_on_boot', false) == true;
    return {
      'data_dir': cfg.dataDirPath,
      'program_dir': cfg.programDir,
      'games_dir': cfg.gamesDir,
      'seed_dir': cfg.seedDir,
      'static_dir': cfg.staticDir,
      'web_dir': cfg.webDir,
      'games_dir_exists': Directory(cfg.gamesDir).existsSync(),
      'static_dir_exists': Directory(cfg.staticDir).existsSync(),
      'web_dir_exists': Directory(cfg.webDir).existsSync(),
      'version': config.version,
      'port_setting': int.tryParse('${db.getSetting('port', config.defaultPort)}') ?? config.defaultPort,
      'lan_ips': netinfo.lanIpv4Candidates(),
      'autostart_setting': autostartSetting,
      'test_hooks': cfg.testHooks,
    };
  }

  Future<Map<String, Object?>> _start(int port, String host) async {
    _requireInit();
    if (_sup != null && _sup!.running) return {'port': _sup!.port, 'base_url': netinfo.baseUrl()};
    if (port < 0 || port > 65535) throw ArgumentError('포트 번호가 올바르지 않습니다.');
    _app ??= server.createApp();
    final sup = supervisor.ServerSupervisor(
      _app!.call,
      port,
      host: host,
      configure: (h) => h.serverHeader = config.appName,
      onEvent: (msg) => _event(EngineEvents.restart, msg),
    );
    await sup.start(); // SocketException 은 그대로 화면으로 (포트 사용 중 안내)
    _sup = sup;
    if (port != 0) db.setSetting('port', sup.port); // Python start(): db.set_setting("port", p)
    _startedAt = clock.wallNow();
    _backup = supervisor.AutoBackup(); // 서버가 켜져 있는 동안 10분마다(최근 24개)
    _housekeeping?.cancel();
    // bin/server.dart 와 같은 1분 주기 정리: 멈춘 세션 정리, 최종 순위 확정, 자동 백업, 네트워크 주소 갱신.
    _housekeeping = Timer.periodic(const Duration(seconds: 60), (_) async {
      try {
        play.expireIdleSessions();
        final_results.maybeFinalize();
        final path = _backup?.tick();
        if (path != null) {
          _lastBackupPath = path;
          _lastBackupAt = clock.wallNow();
        }
        await netinfo.refreshLanIps();
      } catch (e, st) {
        supervisor.logLine('ERROR', 'housekeeping: $e\n$st');
      }
    });
    supervisor.logLine('INFO', 'server started on $host:${sup.port} (teacher desktop)');
    return {'port': sup.port, 'base_url': netinfo.baseUrl()};
  }

  Future<void> _stop() async {
    _housekeeping?.cancel();
    _housekeeping = null;
    _backup = null;
    final s = _sup;
    _sup = null;
    _startedAt = null;
    if (s != null) {
      await s.stop();
      supervisor.logLine('INFO', 'server stopped by teacher');
    }
  }

  /// supervisor.statusSnapshot() 과 같은 내용. 단 배터리 확인(Windows powershell, 동기 실행 ~1초)은
  /// 서버 isolate 를 막지 않도록 화면 쪽(power.dart)에서 비동기로 한다.
  Map<String, Object?> _status() {
    _requireInit();
    final t = clock.now();
    final online = db.q1('SELECT COUNT(*) AS c FROM students WHERE last_seen>?', [t - 120])!['c'];
    final last = db.q1('SELECT MAX(last_seen) AS m FROM students')!['m'] as num?;
    final n = tag_setup.rewriteCount();
    final sup = _sup;
    return {
      'running': sup != null && sup.running,
      'port': sup?.port,
      'restarts': sup?.restarts ?? 0,
      'last_restart_msg': sup?.lastRestartMsg ?? '',
      'base_url': netinfo.baseUrl(),
      'lan_ips': netinfo.lanIpv4Candidates(),
      'phones_online': online,
      'last_request': (last != null && last != 0) ? clock.strftime('%H:%M:%S', last.toDouble()) : '아직 없음',
      'server_ip': netinfo.serverIp(),
      'ip_warning': supervisor.ipWarning(),
      'tag_rewrite_warning': n > 0 ? '태그 $n개 재기록 필요 (서버 주소가 바뀌었습니다)' : '',
      'backup_count': _backup?.count ?? 0,
      'last_backup_at': _lastBackupAt,
      'last_backup_path': _lastBackupPath,
      'started_at': _startedAt,
    };
  }
}
