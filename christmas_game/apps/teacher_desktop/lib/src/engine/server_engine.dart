/// 내장 서버 엔진 — **화면(메인) isolate 쪽** 핸들.
///
/// [ServerEngine] 은 엔진 isolate(engine_isolate.dart)를 띄우고 명령을 보낸다. 화면 코드는 [EngineApi] 만 알면 된다
/// (위젯 테스트는 가짜 EngineApi 를 쓴다).
library;

import 'dart:async';
import 'dart:isolate';

import 'engine_isolate.dart';

/// 엔진 시작 시 정보 (`init` 결과).
class EngineInfo {
  final String dataDir;
  final String programDir;
  final String gamesDir;
  final String webDir;
  final bool gamesDirExists;
  final bool staticDirExists;
  final bool webDirExists;
  final String version;
  final int portSetting;
  final List<String> lanIps;
  final bool autostartSetting;
  final bool testHooks;

  const EngineInfo({
    required this.dataDir,
    required this.programDir,
    this.gamesDir = '',
    this.webDir = '',
    this.gamesDirExists = true,
    this.staticDirExists = true,
    this.webDirExists = false,
    this.version = '',
    this.portSetting = 8080,
    this.lanIps = const [],
    this.autostartSetting = false,
    this.testHooks = false,
  });

  factory EngineInfo.fromMap(Map m) => EngineInfo(
    dataDir: m['data_dir'] as String,
    programDir: m['program_dir'] as String,
    gamesDir: m['games_dir'] as String? ?? '',
    webDir: m['web_dir'] as String? ?? '',
    gamesDirExists: m['games_dir_exists'] == true,
    staticDirExists: m['static_dir_exists'] == true,
    webDirExists: m['web_dir_exists'] == true,
    version: m['version'] as String? ?? '',
    portSetting: (m['port_setting'] as num?)?.toInt() ?? 8080,
    lanIps: [for (final x in (m['lan_ips'] as List? ?? const [])) '$x'],
    autostartSetting: m['autostart_setting'] == true,
    testHooks: m['test_hooks'] == true,
  );
}

/// 엔진 상태 요약 (`status` 결과, 5초마다).
class EngineStatus {
  final bool running;
  final int? port;
  final int restarts;
  final String lastRestartMsg;
  final String baseUrl;
  final List<String> lanIps;
  final int phonesOnline;
  final String lastRequest;
  final String serverIp;
  final String ipWarning;
  final String tagRewriteWarning;
  final int backupCount;
  final double? lastBackupAt;
  final String? lastBackupPath;

  const EngineStatus({
    this.running = false,
    this.port,
    this.restarts = 0,
    this.lastRestartMsg = '',
    this.baseUrl = '',
    this.lanIps = const [],
    this.phonesOnline = 0,
    this.lastRequest = '아직 없음',
    this.serverIp = '',
    this.ipWarning = '',
    this.tagRewriteWarning = '',
    this.backupCount = 0,
    this.lastBackupAt,
    this.lastBackupPath,
  });

  factory EngineStatus.fromMap(Map m) => EngineStatus(
    running: m['running'] == true,
    port: (m['port'] as num?)?.toInt(),
    restarts: (m['restarts'] as num?)?.toInt() ?? 0,
    lastRestartMsg: m['last_restart_msg'] as String? ?? '',
    baseUrl: m['base_url'] as String? ?? '',
    lanIps: [for (final x in (m['lan_ips'] as List? ?? const [])) '$x'],
    phonesOnline: (m['phones_online'] as num?)?.toInt() ?? 0,
    lastRequest: m['last_request'] as String? ?? '',
    serverIp: m['server_ip'] as String? ?? '',
    ipWarning: m['ip_warning'] as String? ?? '',
    tagRewriteWarning: m['tag_rewrite_warning'] as String? ?? '',
    backupCount: (m['backup_count'] as num?)?.toInt() ?? 0,
    lastBackupAt: (m['last_backup_at'] as num?)?.toDouble(),
    lastBackupPath: m['last_backup_path'] as String?,
  );
}

/// 엔진 명령 실패. [portBusy] = 포트를 쓸 수 없음(SocketException).
class EngineException implements Exception {
  final String message;
  final bool portBusy;
  EngineException(this.message, {this.portBusy = false});
  @override
  String toString() => message;
}

/// 화면이 쓰는 엔진 인터페이스.
abstract class EngineApi {
  Future<EngineInfo> init({String? dataDir, String? programDir, Map<String, String>? env});

  /// 서버 시작 → 실제 포트.
  Future<int> start(int port, {String host = '0.0.0.0'});
  Future<void> stop();
  Future<EngineStatus> status();
  Future<void> setSetting(String key, Object? value);
  Future<bool> adminPasswordSet();
  Future<String?> backupNow();
  Future<void> simulateCrash();

  /// 자동 재시작 등 엔진 알림 문구.
  Stream<String> get restartEvents;
  Future<void> dispose();
}

/// 백그라운드 isolate 로 서버를 돌리는 실제 엔진.
class ServerEngine implements EngineApi {
  final SendPort _toEngine;
  final ReceivePort _fromEngine;
  final Isolate _isolate;
  final _pending = <int, Completer<Object?>>{};
  final _events = StreamController<String>.broadcast();
  int _seq = 0;
  bool _disposed = false;

  ServerEngine._(this._toEngine, this._fromEngine, this._isolate, Stream<Object?> rest) {
    rest.listen(_onMessage);
  }

  /// 엔진 isolate 를 띄운다.
  static Future<ServerEngine> spawn() async {
    final rp = ReceivePort();
    final iso = await Isolate.spawn(engineIsolateMain, <Object?>[rp.sendPort], debugName: 'cg-server-engine', errorsAreFatal: false);
    final stream = rp.asBroadcastStream();
    final send = await stream.first as SendPort;
    return ServerEngine._(send, rp, iso, stream);
  }

  void _onMessage(Object? raw) {
    if (raw is! Map) return;
    final ev = raw['event'];
    if (ev != null) {
      if (ev == EngineEvents.restart) _events.add('${raw['message']}');
      return;
    }
    final c = _pending.remove(raw['id']);
    if (c == null) return;
    if (raw['ok'] == true) {
      c.complete(raw['result']);
    } else {
      c.completeError(EngineException('${raw['error']}', portBusy: raw['socket'] == true));
    }
  }

  Future<Object?> _call(String cmd, [Map<String, Object?>? args]) {
    if (_disposed) return Future.error(EngineException('엔진이 종료되었습니다.'));
    final id = ++_seq;
    final c = Completer<Object?>();
    _pending[id] = c;
    _toEngine.send({'id': id, 'cmd': cmd, 'args': args});
    return c.future;
  }

  @override
  Future<EngineInfo> init({String? dataDir, String? programDir, Map<String, String>? env}) async =>
      EngineInfo.fromMap((await _call(EngineCommands.init, {'dataDir': dataDir, 'programDir': programDir, 'env': env}))! as Map);

  @override
  Future<int> start(int port, {String host = '0.0.0.0'}) async {
    final r = (await _call(EngineCommands.start, {'port': port, 'host': host}))! as Map;
    return (r['port'] as num).toInt();
  }

  @override
  Future<void> stop() => _call(EngineCommands.stop);

  @override
  Future<EngineStatus> status() async => EngineStatus.fromMap((await _call(EngineCommands.status))! as Map);

  @override
  Future<void> setSetting(String key, Object? value) => _call(EngineCommands.setSetting, {'key': key, 'value': value});

  @override
  Future<bool> adminPasswordSet() async => ((await _call(EngineCommands.adminState))! as Map)['pw_set'] == true;

  @override
  Future<String?> backupNow() async => ((await _call(EngineCommands.backupNow))! as Map)['path'] as String?;

  @override
  Future<void> simulateCrash() => _call(EngineCommands.simulateCrash);

  @override
  Stream<String> get restartEvents => _events.stream;

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    try {
      await _call(EngineCommands.shutdown).timeout(const Duration(seconds: 5));
    } catch (_) {}
    _disposed = true;
    _fromEngine.close();
    _isolate.kill(priority: Isolate.immediate);
    await _events.close();
  }
}
