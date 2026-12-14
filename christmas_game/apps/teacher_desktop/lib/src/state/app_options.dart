/// 실행 옵션 (명령줄 인자 / 환경변수 / 테스트에서 직접).
///
///   cg_teacher_desktop [--port 8080] [--host 0.0.0.0] [--data-dir 경로] [--program-dir 경로] [--no-autostart-server]
library;

class AppOptions {
  /// 데이터 폴더. null → CG_DATA_DIR → 운영체제 기본값(서버 Config 규칙)
  final String? dataDir;

  /// 프로그램 폴더. null → program_dir.dart 규칙
  final String? programDir;

  /// 포트 지정. null → DB 설정 `port` (기본 8080)
  final int? port;
  final String host;

  /// 창이 뜨면 바로 서버 시작 (legacy root.after(300, start))
  final bool autoStartServer;

  /// 서버 isolate 에 줄 추가 환경변수 (테스트: CG_TEST_HOOKS 등)
  final Map<String, String>? env;

  const AppOptions({this.dataDir, this.programDir, this.port, this.host = '0.0.0.0', this.autoStartServer = true, this.env});

  static AppOptions parse(List<String> args) {
    String? dataDir, programDir;
    int? port;
    var host = '0.0.0.0';
    var auto = true;
    for (var i = 0; i < args.length; i++) {
      String? next() => i + 1 < args.length ? args[++i] : null;
      switch (args[i]) {
        case '--data-dir':
          dataDir = next();
        case '--program-dir':
          programDir = next();
        case '--port':
          port = int.tryParse(next() ?? '');
        case '--host':
          host = next() ?? host;
        case '--no-autostart-server':
          auto = false;
      }
    }
    return AppOptions(dataDir: dataDir, programDir: programDir, port: port, host: host, autoStartServer: auto);
  }
}
