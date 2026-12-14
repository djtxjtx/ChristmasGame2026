/// 미니게임 모듈 레지스트리 (Python app/games_registry.py 의 디스크 부분).
///
/// - `<프로그램>/games/<모듈>/manifest.json` 과 `<데이터>/games_extra/<모듈>/manifest.json` 을 읽는다.
/// - 순수 규칙(검증·설정·별·카드)은 cg_core 의 games_registry.dart 에 있다.
/// - 게임 목록·이름·보상은 DB(games 테이블). 이 파일은 특정 게임을 알지 못한다.
///
/// Python 과 다른 점(의도): 프로그램 폴더의 기본 모듈은 entry(game.js) 파일이 없어도 유효하다.
/// Dart/Flutter 판은 게임 화면을 앱 안에서 그리므로 JS 파일을 싣지 않는다. games_extra 의 모듈은
/// Python 과 같이 entry 파일이 있어야 유효하다.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cg_core/cg_core.dart' as core;
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'config.dart';
import 'levels.dart' as levels;

export 'package:cg_core/cg_core.dart'
    show requiredValidation, moduleRe, checkManifest, effectiveSettings, validateResult, starsFor, resolveRule, defaultCards, effectiveCards, cleanCards;

String? _sig;
Map<String, Map<String, Object?>> _mods = {};

List<String> moduleDirs() {
  final dirs = [Config.instance.gamesDir];
  final extra = p.join(dataDir(), extraGamesDirname);
  if (Directory(extra).existsSync()) dirs.add(extra);
  return dirs;
}

List<String> _sortedNames(String base) {
  try {
    final names = Directory(base).listSync().map((e) => p.basename(e.path)).toList()..sort();
    return names;
  } on FileSystemException {
    return const [];
  }
}

String _signature() {
  final parts = <String>[];
  for (final base in moduleDirs()) {
    for (final name in _sortedNames(base)) {
      final mf = File(p.join(base, name, 'manifest.json'));
      if (mf.existsSync()) parts.add('${mf.path}:${mf.statSync().modified.microsecondsSinceEpoch}');
    }
  }
  return parts.join('|');
}

String _dirVersion(String path) {
  final entries = <String>[];
  try {
    for (final e in Directory(path).listSync(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      try {
        final st = e.statSync();
        entries.add('${p.relative(e.path, from: path)}:${st.modified.microsecondsSinceEpoch * 1000}:${st.size}');
      } on FileSystemException {
        continue;
      }
    }
  } on FileSystemException {
    // 무시
  }
  entries.sort();
  return sha1.convert(utf8.encode(entries.join())).toString().substring(0, 10);
}

/// Dart(Flutter) 게임 패키지 폴더인지 (pubspec.yaml 또는 lib/ 가 있음).
bool isDartGame(String path) =>
    File(p.join(path, 'pubspec.yaml')).existsSync() || Directory(p.join(path, 'lib')).existsSync();

/// load_modules(force) — 모듈 이름 → {name, path, manifest, errors, valid, version, builtin}
Map<String, Map<String, Object?>> loadModules({bool force = false}) {
  final sig = _signature();
  if (!force && sig == _sig) return _mods;
  final mods = <String, Map<String, Object?>>{};
  final builtinDir = Config.instance.gamesDir;
  for (final base in moduleDirs()) {
    for (final name in _sortedNames(base)) {
      final path = p.join(base, name);
      final mf = File(p.join(path, 'manifest.json'));
      if (!(core.moduleRe.hasMatch(name) && mf.existsSync()) || mods.containsKey(name)) continue;
      Map man;
      List<String> errs;
      try {
        final decoded = jsonDecode(mf.readAsStringSync());
        if (decoded is! Map) throw const FormatException('manifest 가 객체가 아닙니다');
        man = decoded;
        errs = core.checkManifest(man);
        if (man['module'] != name) errs.add('manifest 의 module 값이 폴더 이름과 다릅니다');
        // entry 파일 확인은 예전 JS 게임(추가 게임 폴더)에만 한다.
        // 프로그램에 들어 있는 기본 모듈과 Dart(Flutter) 게임 패키지(pubspec.yaml 또는 lib/ 있음)는 entry 파일이 없다.
        // 결과 검증 규칙(validation) 검사는 checkManifest 에서 모든 모듈에 그대로 적용된다.
        final builtin = p.equals(base, builtinDir);
        final dartGame = isDartGame(path);
        if (!builtin && !dartGame && !File(p.join(path, (man['entry'] ?? 'game.js').toString())).existsSync()) {
          errs.add('entry 스크립트 파일이 없습니다');
        }
      } catch (e) {
        man = {'module': name, 'title': name};
        errs = ['manifest.json 을 읽을 수 없습니다: $e'];
      }
      mods[name] = {
        'name': name,
        'path': path,
        'manifest': man,
        'errors': errs,
        'valid': errs.isEmpty,
        'version': _dirVersion(path),
      };
    }
  }
  _sig = sig;
  _mods = mods;
  return mods;
}

/// 테스트 훅·관리 도구용: 다음 호출 때 다시 읽게 한다 (Python `_cache["sig"] = None`).
void resetCache() => _sig = null;

Map<String, Object?>? getModule(String? name) => name == null ? null : loadModules()[name];

Map manifestOf(Map<String, Object?> mod) => mod['manifest'] as Map;

/// module_file(name, relpath): 모듈 폴더 밖은 거부.
String? moduleFile(String name, String relpath) {
  final mod = getModule(name);
  if (mod == null) return null;
  final base = p.normalize(mod['path'] as String);
  final full = p.normalize(p.join(base, relpath));
  if (!p.isWithin(base, full)) return null;
  return File(full).existsSync() ? full : null;
}

/// clean_settings_input(manifest, data)
(Map<String, Object?>, List<String>) cleanSettingsInput(Map manifest, Object? data) =>
    core.cleanSettingsInput(manifest, data, levels.levelNames());

/// howto_video(mod)
String? howtoVideo(Map<String, Object?> mod) {
  final v = ((manifestOf(mod)['howto_video'] ?? '') as Object).toString().trim();
  if (v.isEmpty || !core.videoExt.any((e) => v.toLowerCase().endsWith(e))) return null;
  return moduleFile(mod['name'] as String, v) != null ? v : null;
}
