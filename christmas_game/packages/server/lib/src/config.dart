/// 경로 및 기본 설정 (Python app/config.py).
///
/// 프로그램 폴더(실행 파일, 게임 모듈 리소스, seed, 웹 빌드)와 데이터 폴더(DB, 업로드, 백업)를 분리한다.
///
/// 데이터 폴더 결정 순서: `--data-dir` → 환경변수 `CG_DATA_DIR` → 운영체제 기본값
///   - Windows : %LOCALAPPDATA%\ChristmasGame2026
///   - macOS   : ~/Library/Application Support/ChristmasGame2026
///   - Linux   : ~/.christmasgame2026 (Python 판과 같음)
///
/// 프로그램 폴더 결정 순서: `--program-dir` → 환경변수 `CG_PROGRAM_DIR` → 실행 파일 폴더(seed/ 가 있으면)
///   → 개발용: packages/server/assets (게임 폴더는 packages/games).
/// 프로그램 폴더 구성: games/ (모듈 리소스: manifest.json + assets), seed/, static/ (예전 HTML 화면),
///   web/ (학생용 Flutter 웹 빌드, 이후 단계).
library;

import 'dart:io';

import 'package:path/path.dart' as p;

const appName = 'ChristmasGame2026';
const version = '3.10.0';
const defaultPort = 8080;
const extraGamesDirname = 'games_extra';
const maxUploadBytes = 5 * 1024 * 1024;
const dataSubdirs = ['uploads/promo', 'uploads/products', 'uploads/games', 'backups', 'logs', 'export'];

class Config {
  final String dataDirPath;
  final String programDir;
  final String gamesDir;
  final String seedDir;
  final String staticDir;
  final String webDir;

  /// CG_TEST_HOOKS=1 일 때만 true. 운영에서는 절대 켜지 않는다.
  final bool testHooks;

  /// CG_STUDENT_WEB=0 이면 web/ 이 있어도 예전 HTML 학생 화면을 쓴다.
  final bool studentWebAllowed;

  Config._(this.dataDirPath, this.programDir, this.gamesDir, this.seedDir, this.staticDir, this.webDir, this.testHooks,
      this.studentWebAllowed);

  static Config? _instance;
  static Config get instance => _instance ?? (throw StateError('Config.init() 을 먼저 호출하세요'));

  /// [webDir]: 학생 웹 빌드 폴더 (기본 `<프로그램>/web`, 환경변수 `CG_WEB_DIR`). index.html 이 있으면 학생 화면은
  /// Flutter 웹(student_web.dart)이 맡고, 없으면 예전 HTML 화면(static/student)을 그대로 쓴다.
  static Config init({String? dataDir, String? programDir, String? webDir, Map<String, String>? env}) {
    final e = env ?? Platform.environment;
    final data = dataDir ?? (e['CG_DATA_DIR']?.isNotEmpty == true ? e['CG_DATA_DIR']! : defaultDataDir(e));
    final prog = programDir ?? (e['CG_PROGRAM_DIR']?.isNotEmpty == true ? e['CG_PROGRAM_DIR']! : _defaultProgramDir());
    String firstDir(List<String> cands) => cands.firstWhere((d) => Directory(d).existsSync(), orElse: () => cands.first);
    final games = firstDir([p.join(prog, 'games'), p.normalize(p.join(prog, '..', '..', 'games'))]);
    final cfg = Config._(
      p.absolute(data),
      p.absolute(prog),
      p.absolute(games),
      p.absolute(p.join(prog, 'seed')),
      p.absolute(p.join(prog, 'static')),
      p.absolute(webDir ?? (e['CG_WEB_DIR']?.isNotEmpty == true ? e['CG_WEB_DIR']! : p.join(prog, 'web'))),
      e['CG_TEST_HOOKS'] == '1',
      e['CG_STUDENT_WEB'] != '0',
    );
    _instance = cfg;
    cfg.dataDir();
    return cfg;
  }

  static String defaultDataDir(Map<String, String> e) {
    if (Platform.isWindows) {
      final base = e['LOCALAPPDATA'] ?? e['USERPROFILE'] ?? '.';
      return p.join(base, appName);
    }
    final home = e['HOME'] ?? '.';
    if (Platform.isMacOS) return p.join(home, 'Library', 'Application Support', appName);
    return p.join(home, '.${appName.toLowerCase()}');
  }

  static String _defaultProgramDir() {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    if (Directory(p.join(exeDir, 'seed')).existsSync()) return exeDir;
    // 개발 실행(dart run bin/server.dart): packages/server/bin/server.dart → packages/server/assets
    try {
      final script = Platform.script.toFilePath();
      final pkg = p.dirname(p.dirname(script));
      final assets = p.join(pkg, 'assets');
      if (Directory(p.join(assets, 'seed')).existsSync()) return assets;
    } catch (_) {}
    return p.join(Directory.current.path, 'assets');
  }

  /// Python config.data_dir(): 폴더와 하위 폴더를 만들고 경로를 돌려준다.
  String dataDir() {
    Directory(dataDirPath).createSync(recursive: true);
    for (final sub in dataSubdirs) {
      final d = Directory(p.join(dataDirPath, sub));
      if (!d.existsSync()) d.createSync(recursive: true);
    }
    return dataDirPath;
  }
}

/// Python config.data_dir()
String dataDir() => Config.instance.dataDir();
