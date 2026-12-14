/// 서버 컴퓨터 보호 (Python app/supervisor.py 전체, v3.5 4항 · v3.6 수정 반영).
///
/// - [ServerSupervisor]: HTTP 서버가 멈추면(닫히거나 오류로 끝나면) 3초 안에 같은 포트로 다시 시작하고
///   logs/server.log 와 화면(onEvent)에 알린다. 사용자가 [ServerSupervisor.stop] 한 것은 다시 켜지 않는다.
/// - [AutoBackup]: 서버가 켜져 있는 동안 10분마다 DB 를 복사(backups/auto, 최근 24개만 유지). 행사 종료와 무관.
/// - 절전 방지·배터리 경고·자동 실행: Windows 전용. 다른 OS 에서는 아무 일도 하지 않는다(false/null 반환) —
///   단, 자동 실행 바로가기는 Python 판처럼 .cmd 파일을 만든다.
/// - 상태 요약: 접속 중인 휴대폰 수, 마지막 학생 요청 시각, 서버 IP, 태그에 기록된 주소와 다르면 빨간 경고.
library;

import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;

import 'clock.dart';
import 'config.dart';
import 'db.dart' as db;
import 'netinfo.dart' as netinfo;
import 'tag_setup.dart' as tag_setup;

const restartCheckMs = 500; // 감시 주기 (3초 안 재시작 목표)
const backupIntervalSec = 600; // 10분
const backupKeep = 24;
const ipChangedMsg = 'IP 가 바뀌었습니다. 공유기 DHCP 예약을 확인하거나 태그를 다시 기록하세요';
const batteryMsg = '충전기를 연결하세요';

/// logs/server.log 에 한 줄 남긴다(실패해도 무시).
void logLine(String level, String msg) {
  try {
    final f = File(p.join(dataDir(), 'logs', 'server.log'));
    f.writeAsStringSync('${strftime('%Y-%m-%d %H:%M:%S', wallNow())} $level supervisor: $msg\n', mode: FileMode.append);
  } catch (_) {}
  stderr.writeln('[supervisor] $msg');
}

// ---------------------------------------------------------------- 서버 자동 재시작

/// 감시 대상 HTTP 서버 하나. [close] 로 닫히면(또는 오류로 끝나면) [dead] 가 된다.
class SupervisedServer {
  final HttpServer http;
  bool dead = false;
  SupervisedServer(this.http);

  int get port => http.port;

  Future<void> close() => http.close(force: true);
}

/// 서버 프로세스 안에서 HTTP 서버를 감시하고 멈추면 다시 띄운다.
class ServerSupervisor {
  final FutureOr<shelf.Response> Function(shelf.Request) handler;
  final String host;
  int port;
  final void Function(String msg)? onEvent;
  final void Function(HttpServer srv)? configure;

  SupervisedServer? srv;
  int restarts = 0;
  String lastRestartMsg = '';
  Timer? _watch;
  bool _stopped = true;
  bool _launching = false;

  ServerSupervisor(this.handler, this.port, {this.host = '0.0.0.0', this.onEvent, this.configure});

  /// 처음 시작. 포트를 못 쓰면 SocketException 을 그대로 올린다(화면에서 안내).
  Future<void> start() async {
    _stopped = false;
    await _launch();
    port = srv!.port; // --port 0 이면 실제로 받은 포트로 고정(재시작 때 같은 포트)
    _watch = Timer.periodic(const Duration(milliseconds: restartCheckMs), (_) => _check());
  }

  Future<void> _launch() async {
    final http = await HttpServer.bind(host, port, shared: false);
    http.autoCompress = false;
    http.defaultResponseHeaders.clear();
    configure?.call(http);
    final s = SupervisedServer(http);
    final ctrl = StreamController<HttpRequest>();
    http.listen(ctrl.add, onError: (Object e, StackTrace st) {
      logLine('ERROR', 'server crashed: $e');
      s.dead = true;
      ctrl.close();
    }, onDone: () {
      s.dead = true;
      ctrl.close();
    }, cancelOnError: true);
    shelf_io.serveRequests(ctrl.stream, handler, poweredByHeader: null);
    srv = s;
  }

  Future<void> _check() async {
    if (_stopped || _launching) return;
    final s = srv;
    if (s != null && !s.dead) return;
    _launching = true;
    try {
      if (s != null) {
        try {
          await s.close();
        } catch (_) {}
      }
      await _launch();
      if (_stopped) {
        await srv?.close();
        return;
      }
      restarts++;
      lastRestartMsg = '서버를 자동으로 다시 시작했습니다(${strftime('%H:%M:%S', wallNow())})';
      logLine('WARNING', lastRestartMsg);
      try {
        onEvent?.call(lastRestartMsg);
      } catch (_) {}
    } on SocketException {
      logLine('WARNING', 'server restart failed (port busy), retrying');
    } finally {
      _launching = false;
    }
  }

  Future<void> stop() async {
    _stopped = true;
    _watch?.cancel();
    final s = srv;
    srv = null;
    if (s != null) {
      try {
        await s.close();
      } catch (_) {}
    }
  }

  bool get running => !_stopped && srv != null && !srv!.dead;
}

// ---------------------------------------------------------------- 10분 자동 백업

String autoBackupDir() {
  final d = p.join(dataDir(), 'backups', 'auto');
  Directory(d).createSync(recursive: true);
  return d;
}

/// 서버가 켜져 있는 동안 10분마다 백업 (backups/auto, 최근 [keep]개). [tick] 을 자주(1분 이하 간격) 부른다.
/// [clock] 을 바꿔 끼울 수 있다(기본: 실제 시각).
class AutoBackup {
  final int interval;
  final int keep;
  final double Function() clock;
  double last;
  int count = 0;

  AutoBackup({this.interval = backupIntervalSec, this.keep = backupKeep, double Function()? clock})
      : clock = clock ?? wallNow,
        last = (clock ?? wallNow)(); // 시작 직후에는 시작 백업이 이미 있으므로 10분 뒤 첫 백업

  String? tick() {
    final t = clock();
    if (t - last < interval) return null;
    last = t;
    return backupNow(t);
  }

  String? backupNow([double? t]) {
    t ??= clock();
    final src = db.dbPath();
    if (!File(src).existsSync()) return null;
    final d = autoBackupDir();
    final name = '${strftime('christmas_%Y%m%d_%H%M%S', t)}_${count.toString().padLeft(4, '0')}_auto.db';
    final dest = p.join(d, name);
    try {
      db.connect().raw.execute('VACUUM INTO ?', [dest]); // 사용 중에도 안전한 온라인 복사
    } catch (e) {
      logLine('ERROR', 'auto backup failed: $e');
      return null;
    }
    count++;
    prune();
    return dest;
  }

  void prune() {
    final d = autoBackupDir();
    final files = Directory(d).listSync().whereType<File>().map((f) => p.basename(f.path)).where((n) => n.endsWith('_auto.db')).toList()
      ..sort();
    if (files.length <= keep) return;
    for (final old in files.sublist(0, files.length - keep)) {
      try {
        File(p.join(d, old)).deleteSync();
      } catch (_) {}
    }
  }
}

// ---------------------------------------------------------------- Windows 전용

const int _esContinuous = 0x80000000;
const int _esSystemRequired = 0x00000001;

typedef _SetStateC = ffi.Uint32 Function(ffi.Uint32);
typedef _SetStateD = int Function(int);

bool _setExecState(int flags) {
  if (!Platform.isWindows) return false;
  try {
    final k = ffi.DynamicLibrary.open('kernel32.dll');
    final f = k.lookupFunction<_SetStateC, _SetStateD>('SetThreadExecutionState');
    return f(flags) != 0;
  } catch (_) {
    return false;
  }
}

/// 절전 모드 진입 방지(화면 꺼짐은 허용). Windows 외에는 false. (실기 미검증)
bool preventSleep() => _setExecState(_esContinuous | _esSystemRequired);

bool allowSleep() => _setExecState(_esContinuous);

/// true = 충전기 빠짐, false = 전원 연결, null = 알 수 없음(데스크톱·다른 OS). (Windows 실기 미검증)
bool? onBattery() {
  if (!Platform.isWindows) return null;
  try {
    final r = Process.runSync('powershell', [
      '-NoProfile', '-NonInteractive', '-Command',
      'Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus',
    ]);
    final out = '${r.stdout}'.trim();
    if (out == 'Offline') return true;
    if (out == 'Online') return false;
    return null;
  } catch (_) {
    return null;
  }
}

String? startupFolder() {
  final appdata = Platform.environment['APPDATA'];
  if (appdata == null || appdata.isEmpty) return null;
  return p.join(appdata, 'Microsoft', 'Windows', 'Start Menu', 'Programs', 'Startup');
}

const shortcutName = 'ChristmasGame';

/// 시작프로그램 폴더에 바로가기(.lnk, 실패 시 .cmd)를 만들거나 지운다. 결과 경로 또는 null.
String? setAutostart(bool enabled, [String? folder]) {
  folder ??= startupFolder();
  if (folder == null) return null;
  final lnk = p.join(folder, '$shortcutName.lnk');
  final cmd = p.join(folder, '$shortcutName.cmd');
  if (!enabled) {
    for (final f in [lnk, cmd]) {
      try {
        File(f).deleteSync();
      } catch (_) {}
    }
    return null;
  }
  Directory(folder).createSync(recursive: true);
  final exe = Platform.resolvedExecutable;
  final workdir = p.dirname(exe);
  if (Platform.isWindows) {
    const ps = r'$s=(New-Object -ComObject WScript.Shell).CreateShortcut($env:CG_LNK);'
        r'$s.TargetPath=$env:CG_EXE;$s.Arguments=$env:CG_ARGS;$s.WorkingDirectory=$env:CG_WD;$s.Save()';
    try {
      final r = Process.runSync('powershell', ['-NoProfile', '-NonInteractive', '-Command', ps],
          environment: {'CG_LNK': lnk, 'CG_EXE': exe, 'CG_ARGS': '', 'CG_WD': workdir});
      if (r.exitCode == 0 && File(lnk).existsSync()) return lnk;
    } catch (_) {
      logLine('WARNING', 'shortcut via powershell failed; writing .cmd');
    }
  }
  File(cmd).writeAsStringSync('@echo off\r\ncd /d "$workdir"\r\nstart "" "$exe" \r\n');
  return cmd;
}

bool autostartEnabled([String? folder]) {
  folder ??= startupFolder();
  if (folder == null) return false;
  return ['.lnk', '.cmd'].any((ext) => File(p.join(folder!, '$shortcutName$ext')).existsSync());
}

// ---------------------------------------------------------------- 상태 요약 (프로그램 창)

String? _tagHost;

/// 메모리에 기억한 마지막 태그 주소를 지운다(Python `_tag_host["v"] = None`).
void resetTagHostCache([String? v]) => _tagHost = v;

bool isLocalHost(String? host) {
  final h = (host ?? '').split(':').first.toLowerCase();
  return h == 'localhost' || h.isEmpty || h.startsWith('127.');
}

/// 학생 폰이 NFC 태그 URL 로 들어온 Host(= 태그에 기록된 주소)를 기억한다.
void noteTagHost(String host) {
  if (isLocalHost(host)) return;
  if (_tagHost == host) return;
  _tagHost = host;
  try {
    db.tx((c) {
      db.setSetting('tag_host_seen', host, c);
      db.setSetting('tag_host_seen_at', now(), c);
    });
  } catch (e) {
    logLine('ERROR', 'note_tag_host: $e');
  }
}

String ipWarning() {
  final seen = db.getSetting('tag_host_seen');
  if (seen is! String || seen.isEmpty) return '';
  var cur = netinfo.baseUrl();
  final i = cur.indexOf('://');
  if (i >= 0) cur = cur.substring(i + 3);
  while (cur.endsWith('/')) {
    cur = cur.substring(0, cur.length - 1);
  }
  if (seen.toLowerCase() != cur.toLowerCase()) return '$ipChangedMsg (태그 주소 $seen → 지금 $cur)';
  return '';
}

/// v3.8 "태그 n개 재기록 필요" (tag_setup.rewrite_warning 과 같은 문구)
String _tagRewriteWarning() {
  final n = tag_setup.rewriteCount();
  return n > 0 ? '태그 $n개 재기록 필요 (서버 주소가 바뀌었습니다)' : '';
}

Map<String, Object?> statusSnapshot([double? at]) {
  final t = at ?? now();
  final online = db.q1('SELECT COUNT(*) AS c FROM students WHERE last_seen>?', [t - 120])!['c'];
  final last = db.q1('SELECT MAX(last_seen) AS m FROM students')!['m'] as num?;
  final batt = onBattery();
  return {
    'phones_online': online,
    'last_request': (last != null && last != 0) ? strftime('%H:%M:%S', last.toDouble()) : '아직 없음',
    'server_ip': netinfo.serverIp(),
    'ip_warning': ipWarning(),
    'battery_warning': batt == true ? batteryMsg : '',
    'tag_rewrite_warning': _tagRewriteWarning(),
  };
}
