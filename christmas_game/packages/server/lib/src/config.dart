/// 경로 및 기본 설정 (Python app/config.py).
///
/// 프로그램 폴더(실행 파일, 게임 모듈 리소스, seed, 웹 빌드)와 데이터 폴더(DB, 업로드, 백업)를 분리한다.
///
/// 데이터 폴더 결정 순서: `--data-dir` → 환경변수 `CG_DATA_DIR` → 운영체제 기본값
///   - Windows : %LOCALAPPDATA%\ChristmasGame2026
///   - macOS   : ~/Library/Application Support/ChristmasGame2026
///   - Linux   : ~/.christmasgame2026 (Python 판과 같음)
///
/// macOS 예전 폴더: Python 판(v3)은 Windows 가 아니면 모두 `~/.christmasgame2026` 을 썼다. macOS 에서 새 기본 폴더가 아직 없고
/// 예전 폴더에 christmas.db 가 있으면 [adoptLegacyDataDir] 가 한 번 처리한다(환경변수 `CG_LEGACY_DATA`):
///   - copy (기본) : 예전 폴더를 새 기본 폴더로 통째로 복사(원본은 그대로 둠). 다음 실행부터는 새 폴더만 쓴다.
///   - use         : 예전 폴더를 그대로 데이터 폴더로 쓴다(Python 판으로 되돌아가도 같은 데이터).
///   - ignore      : 아무것도 하지 않음(새 빈 폴더로 시작).
/// 예전 폴더는 어떤 경우에도 지우거나 고치지 않는다. 무엇을 했는지는 [Config.legacyNotice] (서버 시작 출력에도 표시).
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

  /// 예전(Python 판) 데이터 폴더를 복사했거나 그대로 쓰기로 했을 때의 안내(한국어). 없으면 null.
  final String? legacyNotice;

  Config._(this.dataDirPath, this.programDir, this.gamesDir, this.seedDir, this.staticDir, this.webDir, this.testHooks,
      this.studentWebAllowed, [this.legacyNotice]);

  static Config? _instance;
  static Config get instance => _instance ?? (throw StateError('Config.init() 을 먼저 호출하세요'));

  /// [webDir]: 학생 웹 빌드 폴더 (기본 `<프로그램>/web`, 환경변수 `CG_WEB_DIR`). index.html 이 있으면 학생 화면은
  /// Flutter 웹(student_web.dart)이 맡고, 없으면 예전 HTML 화면(static/student)을 그대로 쓴다.
  ///
  /// [macOS]: 시험용(운영체제 흉내). 기본은 Platform.isMacOS.
  static Config init({String? dataDir, String? programDir, String? webDir, Map<String, String>? env, bool? macOS}) {
    final mac = macOS ?? Platform.isMacOS;
    final e = env ?? Platform.environment;
    String? notice;
    var data = dataDir ?? (e['CG_DATA_DIR']?.isNotEmpty == true ? e['CG_DATA_DIR']! : null);
    if (data == null) {
      data = defaultDataDir(e, macOS: mac);
      if (mac) {
        final r = adoptLegacyDataDir(newDir: data, oldDir: legacyPythonDataDir(e), action: parseLegacyAction(e['CG_LEGACY_DATA']));
        data = r.path;
        notice = r.notice;
      }
    }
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
      notice,
    );
    _instance = cfg;
    cfg.dataDir();
    return cfg;
  }

  static String defaultDataDir(Map<String, String> e, {bool? macOS}) {
    if (Platform.isWindows && macOS != true) {
      final base = e['LOCALAPPDATA'] ?? e['USERPROFILE'] ?? '.';
      return p.join(base, appName);
    }
    final home = e['HOME'] ?? '.';
    if (macOS ?? Platform.isMacOS) return p.join(home, 'Library', 'Application Support', appName);
    return p.join(home, '.${appName.toLowerCase()}');
  }

  /// Python 판(v3)의 Windows 외 기본 데이터 폴더 (`~/.christmasgame2026`).
  static String legacyPythonDataDir(Map<String, String> e) => p.join(e['HOME'] ?? '.', '.${appName.toLowerCase()}');

  static LegacyDataAction parseLegacyAction(String? v) => switch ((v ?? '').trim().toLowerCase()) {
    'use' => LegacyDataAction.use,
    'ignore' || 'off' || '0' => LegacyDataAction.ignore,
    _ => LegacyDataAction.copy,
  };

  /// 새 기본 폴더 [newDir] 가 아직 없고 예전 폴더 [oldDir] 에 christmas.db 가 있을 때만 [action] 대로 처리한다.
  /// 그 밖에는 ([newDir], null). 예전 폴더는 읽기만 한다(삭제·수정 없음).
  /// copy: `<newDir>.copying-<pid>` 에 모두 복사(DB·-wal·-shm·pin.key·uploads·backups …)한 뒤 이름을 바꿔 한 번에 나타나게 하고,
  /// 새 폴더에 `COPIED_FROM_PYTHON.txt` 를 남긴다. 복사가 실패하면 반쯤 만든 폴더를 지우고 예전 폴더를 그대로 쓴다(데이터 유실 방지).
  static ({String path, String? notice}) adoptLegacyDataDir({required String newDir, required String oldDir, LegacyDataAction action = LegacyDataAction.copy}) {
    if (action == LegacyDataAction.ignore) return (path: newDir, notice: null);
    if (Directory(newDir).existsSync()) return (path: newDir, notice: null);
    if (p.equals(p.absolute(newDir), p.absolute(oldDir)) || !File(p.join(oldDir, 'christmas.db')).existsSync()) {
      return (path: newDir, notice: null);
    }
    if (action == LegacyDataAction.use) {
      return (path: oldDir, notice: '예전 버전(Python) 데이터 폴더를 그대로 사용합니다: $oldDir');
    }
    final tmp = Directory('$newDir.copying-$pid');
    try {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      _copyTree(Directory(oldDir), tmp);
      File(p.join(tmp.path, 'COPIED_FROM_PYTHON.txt')).writeAsStringSync(
          '이 데이터 폴더는 예전 버전(Python, v3)의 데이터 폴더를 복사한 것입니다.\n'
          '원본(지우지 않음): $oldDir\n'
          '복사한 때: ${DateTime.now().toIso8601String()}\n'
          '예전 버전으로 되돌아가려면 이 폴더의 내용을 원본 위치로 복사하거나, 예전 버전을 CG_DATA_DIR=<이 폴더> 로 실행하세요.\n');
      Directory(p.dirname(newDir)).createSync(recursive: true);
      tmp.renameSync(newDir);
      return (path: newDir, notice: '예전 버전(Python) 데이터 폴더를 복사했습니다: $oldDir → $newDir (원본은 그대로 둠)');
    } catch (e) {
      try {
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      } catch (_) {}
      return (path: oldDir, notice: '예전 데이터 폴더를 복사하지 못해 그대로 사용합니다: $oldDir ($e)');
    }
  }

  static void _copyTree(Directory src, Directory dst) {
    dst.createSync(recursive: true);
    for (final ent in src.listSync(followLinks: false)) {
      final name = p.basename(ent.path);
      if (ent is Directory) {
        _copyTree(ent, Directory(p.join(dst.path, name)));
      } else if (ent is File) {
        final to = File(p.join(dst.path, name));
        ent.copySync(to.path);
        try {
          to.setLastModifiedSync(ent.lastModifiedSync());
        } catch (_) {}
      }
    }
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

/// macOS 예전(Python 판) 데이터 폴더 처리 방법 — [Config.adoptLegacyDataDir].
enum LegacyDataAction { copy, use, ignore }

/// Python config.data_dir()
String dataDir() => Config.instance.dataDir();
