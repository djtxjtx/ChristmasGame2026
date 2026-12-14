// 미니게임 레지스트리 코드 생성기 (v4.0).
//
// 사용 (christmas_game/ 에서):
//   dart run tool/gen_game_registry.dart            # 생성·갱신 (기본 대상: apps/student_web, tool/game_harness)
//   dart run tool/gen_game_registry.dart --check    # CI: 생성물이 최신인지 확인만 (다르면 종료 코드 1)
//   dart run tool/gen_game_registry.dart --app apps/student_web   # 대상 앱 직접 지정(여러 번 가능)
//
// 하는 일
//   1. packages/games/*/ 중 Dart 코드가 있는 폴더(pubspec.yaml + lib/<모듈>.dart)를 찾는다.
//      manifest·assets 만 있는 폴더는 건너뛴다(아직 Dart 로 옮기지 않은 게임).
//   2. 각 대상 앱에
//        lib/src/generated/game_registry.g.dart   — 게임별 deferred import + GameRegistry
//        lib/src/generated/game_manifests.g.dart  — manifest.json 원문(하네스·도구용, 쓰지 않으면 빌드에서 빠짐)
//      을 만들고, 앱 pubspec.yaml 의 게임 패키지 path 의존성 블록을 맞춘다.
//   3. 루트 pubspec.yaml 의 workspace 목록(게임 패키지 블록)을 맞춘다.
//
// 블록 표시(# BEGIN/END GENERATED GAME PACKAGES) 사이만 고친다. 그 밖은 건드리지 않는다.
// 결과는 항상 같은 순서·같은 글자 → 여러 번 실행해도 바뀌는 것이 없다(멱등).
// 외부 패키지 없이 dart:io 만 쓴다.
import 'dart:convert';
import 'dart:io';

const beginMark = '# BEGIN GENERATED GAME PACKAGES (tool/gen_game_registry.dart — 손으로 고치지 마세요)';
const endMarkPrefix = '# END GENERATED GAME PACKAGES';
const endMark = '# END GENERATED GAME PACKAGES';
final moduleRe = RegExp(r'^[A-Za-z0-9_\-]{1,40}$');
final dartIdentModule = RegExp(r'^[a-z0-9_]+$');

class Game {
  Game(this.module, this.packageName, this.manifestText, this.manifest);
  final String module;
  final String packageName;
  final String manifestText;
  final Map<String, dynamic> manifest;
  String get prefix => 'game_$module';
  String get dir => 'packages/games/$module';
}

void main(List<String> args) {
  final check = args.contains('--check');
  final apps = <String>[];
  String? root;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--app' && i + 1 < args.length) apps.add(_norm(args[++i]));
    if (args[i] == '--root' && i + 1 < args.length) root = args[++i];
    if (args[i] == '-h' || args[i] == '--help') {
      stdout.writeln('dart run tool/gen_game_registry.dart [--check] [--app <앱 폴더>]... [--root <christmas_game>]');
      return;
    }
  }
  root ??= _findRoot();
  Directory.current = root;

  final errors = <String>[];
  final games = _scan(errors);
  if (errors.isNotEmpty) {
    stderr.writeln('게임 패키지 오류:');
    for (final e in errors) {
      stderr.writeln('  - $e');
    }
    exit(2);
  }

  final targets = apps.isNotEmpty
      ? apps
      : ['apps/student_web', 'tool/game_harness'].where((a) => File('$a/pubspec.yaml').existsSync()).toList();

  final outputs = <String, String>{}; // 경로 → 내용
  for (final app in targets) {
    final pub = File('$app/pubspec.yaml');
    if (!pub.existsSync()) {
      stderr.writeln('대상 앱이 없습니다: $app');
      exit(2);
    }
    outputs['$app/lib/src/generated/game_registry.g.dart'] = _registryFile(games);
    outputs['$app/lib/src/generated/game_manifests.g.dart'] = _manifestsFile(games);
    final pubText = pub.readAsStringSync();
    outputs['$app/pubspec.yaml'] = _syncBlock(pubText, 'dependencies:', [
      // 생성 파일이 cg_game_kit 를 쓰므로, 앱이 따로 적어 두지 않았으면 블록 안에 넣는다.
      if (!RegExp(r'^  cg_game_kit:', multiLine: true).hasMatch(_withoutBlock(pubText)))
        ...['  cg_game_kit:', '    path: ${_rel(app, 'packages/game_kit')}'],
      for (final g in games) ...['  ${g.packageName}:', '    path: ${_rel(app, g.dir)}'],
    ], app);
  }
  final rootPub = File('pubspec.yaml');
  outputs['pubspec.yaml'] = _syncBlock(rootPub.readAsStringSync(), 'workspace:', [for (final g in games) '  - ${g.dir}'], '.');

  final stale = <String>[];
  for (final e in outputs.entries) {
    final f = File(e.key);
    final cur = f.existsSync() ? f.readAsStringSync() : null;
    if (cur == e.value) continue;
    stale.add(e.key);
    if (!check) {
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(e.value);
    }
  }

  stdout.writeln('게임 패키지 ${games.length}개: ${games.map((g) => g.module).join(', ')}');
  stdout.writeln('대상 앱: ${targets.join(', ')}');
  if (check) {
    if (stale.isEmpty) {
      stdout.writeln('✔ 생성물이 최신입니다.');
      return;
    }
    stderr.writeln('✘ 생성물이 최신이 아닙니다 (dart run tool/gen_game_registry.dart 를 실행하세요):');
    for (final s in stale) {
      stderr.writeln('  - $s');
    }
    exit(1);
  }
  if (stale.isEmpty) {
    stdout.writeln('바뀐 파일 없음.');
  } else {
    for (final s in stale) {
      stdout.writeln('갱신: $s');
    }
    if (stale.any((s) => s.endsWith('pubspec.yaml'))) {
      stdout.writeln('→ 의존성이 바뀌었습니다. flutter pub get 후 다시 빌드하세요.');
    }
  }
}

String _norm(String p) => p.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');

String _findRoot() {
  // 스크립트 위치(…/christmas_game/tool/) 기준, 아니면 현재 폴더에서 위로.
  try {
    final s = File.fromUri(Platform.script).parent.parent;
    if (File('${s.path}/pubspec.yaml').existsSync() && Directory('${s.path}/packages').existsSync()) return s.path;
  } catch (_) {}
  var d = Directory.current;
  while (true) {
    if (File('${d.path}/pubspec.yaml').existsSync() && Directory('${d.path}/packages/games').existsSync()) return d.path;
    if (d.parent.path == d.path) return Directory.current.path;
    d = d.parent;
  }
}

List<Game> _scan(List<String> errors) {
  final base = Directory('packages/games');
  if (!base.existsSync()) return [];
  final dirs = base.listSync().whereType<Directory>().toList()..sort((a, b) => a.path.compareTo(b.path));
  final out = <Game>[];
  for (final d in dirs) {
    final module = d.uri.pathSegments.where((s) => s.isNotEmpty).last;
    final pub = File('${d.path}/pubspec.yaml');
    if (!pub.existsSync()) continue; // manifest·assets 만 있는 폴더 (아직 Dart 코드 없음)
    final lib = File('${d.path}/lib/$module.dart');
    final mf = File('${d.path}/manifest.json');
    if (!moduleRe.hasMatch(module) || !dartIdentModule.hasMatch(module)) {
      errors.add('$module: 폴더(모듈) 이름은 영문 소문자·숫자·밑줄만 쓸 수 있습니다');
      continue;
    }
    final name = RegExp(r'^name:\s*([A-Za-z0-9_]+)\s*$', multiLine: true).firstMatch(pub.readAsStringSync())?.group(1);
    final want = 'cg_game_$module';
    if (name != want) errors.add('$module: pubspec name 이 "$name" 입니다. "$want" 로 바꾸세요');
    if (!lib.existsSync()) {
      errors.add('$module: lib/$module.dart 가 없습니다 (템플릿의 lib/_template.dart 이름을 바꾸세요)');
      continue;
    }
    if (!RegExp(r'MiniGame\s+createGame\s*\(').hasMatch(lib.readAsStringSync())) {
      errors.add('$module: lib/$module.dart 에 `MiniGame createGame()` 가 없습니다');
    }
    if (!mf.existsSync()) {
      errors.add('$module: manifest.json 이 없습니다');
      continue;
    }
    final text = mf.readAsStringSync();
    Map<String, dynamic> m;
    try {
      m = jsonDecode(text) as Map<String, dynamic>;
    } catch (e) {
      errors.add('$module: manifest.json 을 읽을 수 없습니다 ($e)');
      continue;
    }
    if (m['module'] != module) errors.add('$module: manifest.json 의 "module" 이 "${m['module']}" 입니다. 폴더 이름과 같게 하세요');
    final rs = m['result_schema'];
    if (rs is! Map || !rs.containsKey('score')) errors.add('$module: manifest result_schema 에 score 가 없습니다');
    out.add(Game(module, want, text, m));
  }
  return out;
}

String _rel(String from, String to) {
  final depth = _norm(from).split('/').where((s) => s.isNotEmpty && s != '.').length;
  return '${'../' * depth}$to';
}

String _dartString(String s) => jsonEncode(s).replaceAll(r'$', r'\$');

String _num(Object? v) => v is num ? '$v' : 'null';

String _registryFile(List<Game> games) {
  final b = StringBuffer()
    ..writeln('// GENERATED CODE — DO NOT EDIT. 생성: dart run tool/gen_game_registry.dart')
    ..writeln('// 새 게임: packages/games/_template 복사 → 이름 바꾸기 → 생성기 실행 → 다시 빌드.')
    ..writeln('// 각 게임은 deferred import 로 따로 내려받는다(그 게임 화면을 열 때만).')
    ..writeln('// ignore_for_file: library_prefixes, directives_ordering, unnecessary_import')
    ..writeln()
    ..writeln("import 'package:cg_game_kit/cg_game_kit.dart';")
    ..writeln();
  for (final g in games) {
    b.writeln("import 'package:${g.packageName}/${g.module}.dart' deferred as ${g.prefix};");
  }
  b
    ..writeln()
    ..writeln('/// 이 앱에 들어 있는 게임 (모듈 → 지연 로더). 게임 ${games.length}개.')
    ..writeln('final GameRegistry gameRegistry = GameRegistry([');
  for (final g in games) {
    b
      ..writeln('  GameRegistryEntry(')
      ..writeln("    module: '${g.module}',")
      ..writeln("    packageName: '${g.packageName}',")
      ..writeln('    load: () async {')
      ..writeln('      await ${g.prefix}.loadLibrary();')
      ..writeln('      return ${g.prefix}.createGame;')
      ..writeln('    },')
      ..writeln('    resultSchema: {');
    final rs = (g.manifest['result_schema'] as Map).cast<String, dynamic>();
    for (final e in rs.entries) {
      final spec = (e.value as Map).cast<String, dynamic>();
      b.writeln("      '${e.key}': ResultField(type: '${spec['type'] ?? 'int'}', min: ${_num(spec['min'])}, max: ${_num(spec['max'])}),");
    }
    b
      ..writeln('    },')
      ..writeln('  ),');
  }
  b.writeln(']);');
  return b.toString();
}

String _manifestsFile(List<Game> games) {
  final b = StringBuffer()
    ..writeln('// GENERATED CODE — DO NOT EDIT. 생성: dart run tool/gen_game_registry.dart')
    ..writeln('// 각 게임 패키지 manifest.json 원문 (하네스의 가짜 서버·도구용). 쓰지 않는 앱에서는 빌드 때 빠진다.')
    ..writeln()
    ..writeln('/// 모듈 → manifest.json 문자열.')
    ..writeln('const Map<String, String> gameManifests = {');
  for (final g in games) {
    b.writeln("  '${g.module}': ${_dartString(jsonEncode(g.manifest))},");
  }
  b.writeln('};');
  return b.toString();
}

String _withoutBlock(String text) {
  final src = text.split(RegExp(r'\r?\n'));
  final bi = src.indexWhere((l) => l.trim().startsWith('# BEGIN GENERATED GAME PACKAGES'));
  final ei = src.indexWhere((l) => l.trim().startsWith(endMarkPrefix));
  if (bi < 0 || ei <= bi) return text;
  return [...src.sublist(0, bi), ...src.sublist(ei + 1)].join('\n');
}

/// [section] (예: `dependencies:`·`workspace:`) 아래의 생성 블록을 [lines] 로 맞춘다.
String _syncBlock(String text, String section, List<String> lines, String where) {
  final nl = text.contains('\r\n') ? '\r\n' : '\n';
  final src = text.split(RegExp(r'\r?\n'));
  final block = ['  $beginMark', ...lines, '  $endMark'];
  final bi = src.indexWhere((l) => l.trim().startsWith('# BEGIN GENERATED GAME PACKAGES'));
  final ei = src.indexWhere((l) => l.trim().startsWith(endMarkPrefix));
  List<String> out;
  if (bi >= 0 && ei > bi) {
    out = [...src.sublist(0, bi), ...block, ...src.sublist(ei + 1)];
  } else {
    final si = src.indexWhere((l) => l.trimRight() == section);
    if (si < 0) {
      stderr.writeln('$where/pubspec.yaml 에 "$section" 줄이 없습니다');
      exit(2);
    }
    out = [...src.sublist(0, si + 1), ...block, ...src.sublist(si + 1)];
  }
  return out.join(nl);
}
