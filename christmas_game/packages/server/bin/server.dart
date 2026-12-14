/// 크리스마스 게임 서버 실행 파일 (Python app/main.py --headless 에 해당).
///
///   dart run bin/server.dart --port 8080 --host 0.0.0.0 --data-dir <경로> --program-dir <경로>
///
/// 데이터 폴더: --data-dir → 환경변수 CG_DATA_DIR → 운영체제 기본값 (config.dart 참고).
library;

import 'dart:async';
import 'dart:io';

import 'package:cg_server/src/bootstrap.dart' as bootstrap;
import 'package:cg_server/src/config.dart';
import 'package:cg_server/src/db.dart' as db;
import 'package:cg_server/src/final_results.dart' as final_results;
import 'package:cg_server/src/netinfo.dart' as netinfo;
import 'package:cg_server/src/play.dart' as play;
import 'package:cg_server/src/server.dart' as server;
import 'package:cg_server/src/supervisor.dart' as supervisor;

const _usage = '''사용법: server [--port 8080] [--host 0.0.0.0] [--data-dir 경로] [--program-dir 경로]
  --port         접속 포트 (기본: 설정의 port, 없으면 8080)
  --host         연결을 받을 주소 (기본 0.0.0.0 = 학원 Wi-Fi 의 모든 휴대폰)
  --data-dir     데이터 폴더 (DB·업로드·백업). 환경변수 CG_DATA_DIR 로도 지정
  --program-dir  프로그램 폴더 (games/, seed/, static/, web/)
  --web-dir      학생 웹(Flutter) 빌드 폴더 (기본: <프로그램 폴더>/web, 환경변수 CG_WEB_DIR)''';

Future<void> main(List<String> argv) async {
  int? port;
  var host = '0.0.0.0';
  String? dataDir;
  String? programDir;
  String? webDir;
  for (var i = 0; i < argv.length; i++) {
    final a = argv[i];
    String next() {
      if (i + 1 >= argv.length) {
        stderr.writeln('$a 다음에 값이 필요합니다.\n$_usage');
        exit(64);
      }
      return argv[++i];
    }

    switch (a) {
      case '--port':
        port = int.tryParse(next());
        if (port == null) {
          stderr.writeln('포트는 숫자여야 합니다.');
          exit(64);
        }
      case '--host':
        host = next();
      case '--data-dir':
        dataDir = next();
      case '--program-dir':
        programDir = next();
      case '--web-dir':
        webDir = next();
      case '-h' || '--help':
        stdout.writeln(_usage);
        return;
      default:
        stderr.writeln('알 수 없는 옵션: $a\n$_usage');
        exit(64);
    }
  }

  final cfg = Config.init(dataDir: dataDir, programDir: programDir, webDir: webDir);
  bootstrap.initAll(backup: true); // 시작 백업 → 스키마 → 기본값 → 마이그레이션
  await netinfo.refreshLanIps();
  port ??= int.tryParse('${db.getSetting('port', defaultPort)}') ?? defaultPort;

  final app = server.createApp();
  // 서버가 멈추면 3초 안에 같은 포트로 자동 재시작 (Python supervisor.ServerSupervisor).
  // 응답 헤더는 Python(waitress) 과 같게: 기본 헤더(X-XSS-Protection 등) 제거, Server 헤더만.
  final sup = supervisor.ServerSupervisor(app.call, port, host: host, configure: (h) => h.serverHeader = appName);
  await sup.start();

  // 1분마다: 오래 멈춘 게임 세션 정리, 행사 종료 후 최종 순위 확정, 네트워크 주소 갱신, 10분 자동 백업.
  final autoBackup = supervisor.AutoBackup();
  final timer = Timer.periodic(const Duration(seconds: 60), (_) async {
    try {
      play.expireIdleSessions();
      final_results.maybeFinalize();
      autoBackup.tick();
      await netinfo.refreshLanIps();
    } catch (e, st) {
      stderr.writeln('[housekeeping] $e\n$st');
    }
  });

  stdout.writeln('[$appName] 서버 시작: ${netinfo.baseUrl()}  (관리자: http://localhost:${sup.port}/admin)');
  stdout.writeln('데이터 폴더: ${cfg.dataDirPath}');
  if (cfg.legacyNotice != null) stdout.writeln(cfg.legacyNotice);
  if (cfg.testHooks) stdout.writeln('주의: 테스트 훅(CG_TEST_HOOKS=1)이 켜져 있습니다. 행사 운영에는 쓰지 마세요.');
  stdout.writeln('LISTENING ${sup.srv!.http.address.address}:${sup.port}');

  Future<void> shutdown(ProcessSignal sig) async {
    timer.cancel();
    await sup.stop();
    exit(0);
  }

  ProcessSignal.sigint.watch().listen(shutdown);
  if (!Platform.isWindows) ProcessSignal.sigterm.watch().listen(shutdown);
}
