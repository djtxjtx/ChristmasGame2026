// macOS 예전(Python 판) 데이터 폴더(~/.christmasgame2026) 처리 — Config.adoptLegacyDataDir.
// 운영체제와 상관없이 함수 자체를 임시 폴더로 시험한다(Config.init 은 macOS 에서만 이 함수를 부른다).
import 'dart:io';

import 'package:cg_server/src/config.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late String oldDir, newDir;

  void makeOld({bool withDb = true}) {
    Directory(p.join(oldDir, 'uploads', 'promo')).createSync(recursive: true);
    Directory(p.join(oldDir, 'backups')).createSync(recursive: true);
    if (withDb) {
      File(p.join(oldDir, 'christmas.db')).writeAsBytesSync([1, 2, 3, 4]);
      File(p.join(oldDir, 'christmas.db-wal')).writeAsBytesSync([5, 6]);
    }
    File(p.join(oldDir, 'pin.key')).writeAsStringSync('KEY=');
    File(p.join(oldDir, 'uploads', 'promo', 'abc_s.webp')).writeAsBytesSync([9, 9, 9]);
    File(p.join(oldDir, 'backups', 'christmas_20251201_090000_startup.db')).writeAsBytesSync([7]);
  }

  Map<String, List<int>> tree(String root) => {
        for (final f in Directory(root).listSync(recursive: true).whereType<File>()) p.relative(f.path, from: root): f.readAsBytesSync(),
      };

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('cg_legacy_dir_');
    oldDir = p.join(tmp.path, 'home', '.christmasgame2026');
    newDir = p.join(tmp.path, 'home', 'Library', 'Application Support', 'ChristmasGame2026');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('예전 경로 = ~/.christmasgame2026, CG_LEGACY_DATA 해석', () {
    expect(Config.legacyPythonDataDir({'HOME': '/Users/t'}), p.join('/Users/t', '.christmasgame2026'));
    expect(Config.parseLegacyAction(null), LegacyDataAction.copy);
    expect(Config.parseLegacyAction('USE'), LegacyDataAction.use);
    expect(Config.parseLegacyAction('ignore'), LegacyDataAction.ignore);
  });

  test('copy(기본): 새 폴더로 전부 복사, 원본은 그대로', () {
    makeOld();
    final before = tree(oldDir);
    final r = Config.adoptLegacyDataDir(newDir: newDir, oldDir: oldDir);
    expect(r.path, newDir);
    expect(r.notice, contains('복사했습니다'));
    expect(tree(oldDir), before, reason: '원본 폴더 그대로(삭제·수정 없음)');
    final copied = tree(newDir);
    for (final e in before.entries) {
      expect(copied[e.key], e.value, reason: e.key);
    }
    expect(copied.keys, contains('COPIED_FROM_PYTHON.txt'));
    expect(Directory(tmp.path).listSync(recursive: true).where((e) => e.path.contains('.copying-')), isEmpty, reason: '임시 폴더 남지 않음');
    // 두 번째 실행: 새 폴더가 있으므로 아무것도 하지 않음 (새 폴더에서 바뀐 내용 유지)
    File(p.join(newDir, 'christmas.db')).writeAsBytesSync([42]);
    final r2 = Config.adoptLegacyDataDir(newDir: newDir, oldDir: oldDir);
    expect(r2.path, newDir);
    expect(r2.notice, isNull);
    expect(File(p.join(newDir, 'christmas.db')).readAsBytesSync(), [42]);
    expect(tree(oldDir), before);
  });

  test('use: 예전 폴더를 그대로 사용(새 폴더를 만들지 않음)', () {
    makeOld();
    final r = Config.adoptLegacyDataDir(newDir: newDir, oldDir: oldDir, action: LegacyDataAction.use);
    expect(r.path, oldDir);
    expect(r.notice, contains('그대로 사용'));
    expect(Directory(newDir).existsSync(), isFalse);
  });

  test('ignore / 예전 DB 없음 / 새 폴더가 이미 있음 → 새 폴더, 아무것도 안 함', () {
    makeOld(withDb: false);
    expect(Config.adoptLegacyDataDir(newDir: newDir, oldDir: oldDir), (path: newDir, notice: null));
    makeOld();
    expect(Config.adoptLegacyDataDir(newDir: newDir, oldDir: oldDir, action: LegacyDataAction.ignore), (path: newDir, notice: null));
    Directory(newDir).createSync(recursive: true);
    expect(Config.adoptLegacyDataDir(newDir: newDir, oldDir: oldDir), (path: newDir, notice: null));
    expect(Directory(newDir).listSync(), isEmpty);
  });

  test('Config.init: --data-dir·CG_DATA_DIR 가 있으면 예전 폴더를 보지 않음', () {
    makeOld();
    final d = p.join(tmp.path, 'explicit');
    final cfg = Config.init(dataDir: d, programDir: tmp.path, env: {'HOME': p.join(tmp.path, 'home')});
    expect(cfg.dataDirPath, p.absolute(d));
    expect(cfg.legacyNotice, isNull);
    expect(Directory(newDir).existsSync(), isFalse);
  });

  test('Config.init(macOS 흉내): 기본 폴더 없음 + 예전 폴더 → 복사해서 새 폴더 사용, 안내 문구', () {
    makeOld();
    final home = p.join(tmp.path, 'home');
    final cfg = Config.init(programDir: tmp.path, env: {'HOME': home}, macOS: true);
    expect(cfg.dataDirPath, p.absolute(newDir));
    expect(cfg.legacyNotice, contains(oldDir));
    expect(File(p.join(newDir, 'christmas.db')).readAsBytesSync(), [1, 2, 3, 4]);
    expect(File(p.join(oldDir, 'christmas.db')).existsSync(), isTrue, reason: '원본 유지');
    // 다음 실행: 새 폴더 그대로, 안내 없음
    final cfg2 = Config.init(programDir: tmp.path, env: {'HOME': home}, macOS: true);
    expect(cfg2.dataDirPath, p.absolute(newDir));
    expect(cfg2.legacyNotice, isNull);
  });

  test('Config.init(macOS 흉내, CG_LEGACY_DATA=use): 예전 폴더를 데이터 폴더로', () {
    makeOld();
    final cfg = Config.init(programDir: tmp.path, env: {'HOME': p.join(tmp.path, 'home'), 'CG_LEGACY_DATA': 'use'}, macOS: true);
    expect(cfg.dataDirPath, p.absolute(oldDir));
    expect(Directory(newDir).existsSync(), isFalse);
  });
}
