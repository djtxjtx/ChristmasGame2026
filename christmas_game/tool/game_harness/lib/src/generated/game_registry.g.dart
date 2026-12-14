// GENERATED CODE — DO NOT EDIT. 생성: dart run tool/gen_game_registry.dart
// 새 게임: packages/games/_template 복사 → 이름 바꾸기 → 생성기 실행 → 다시 빌드.
// 각 게임은 deferred import 로 따로 내려받는다(그 게임 화면을 열 때만).
// ignore_for_file: library_prefixes, directives_ordering, unnecessary_import

import 'package:cg_game_kit/cg_game_kit.dart';

import 'package:cg_game__template/_template.dart' deferred as game__template;
import 'package:cg_game_bell_memory/bell_memory.dart' deferred as game_bell_memory;
import 'package:cg_game_catch_gifts/catch_gifts.dart' deferred as game_catch_gifts;
import 'package:cg_game_code_breaker/code_breaker.dart' deferred as game_code_breaker;
import 'package:cg_game_elf_tap/elf_tap.dart' deferred as game_elf_tap;
import 'package:cg_game_jewel_pop/jewel_pop.dart' deferred as game_jewel_pop;
import 'package:cg_game_memory_cards/memory_cards.dart' deferred as game_memory_cards;
import 'package:cg_game_santa_run/santa_run.dart' deferred as game_santa_run;
import 'package:cg_game_snow_maze/snow_maze.dart' deferred as game_snow_maze;
import 'package:cg_game_spot_diff/spot_diff.dart' deferred as game_spot_diff;
import 'package:cg_game_typing_magic/typing_magic.dart' deferred as game_typing_magic;

/// 이 앱에 들어 있는 게임 (모듈 → 지연 로더). 게임 11개.
final GameRegistry gameRegistry = GameRegistry([
  GameRegistryEntry(
    module: '_template',
    packageName: 'cg_game__template',
    load: () async {
      await game__template.loadLibrary();
      return game__template.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 1000),
      'taps': ResultField(type: 'int', min: 0, max: 5000),
    },
  ),
  GameRegistryEntry(
    module: 'bell_memory',
    packageName: 'cg_game_bell_memory',
    load: () async {
      await game_bell_memory.loadLibrary();
      return game_bell_memory.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 1400),
      'rounds': ResultField(type: 'int', min: 0, max: 12),
      'max_len': ResultField(type: 'int', min: 0, max: 12),
      'lives_left': ResultField(type: 'int', min: 0, max: 5),
      'success': ResultField(type: 'int', min: 0, max: 1),
      'mistakes': ResultField(type: 'int', min: 0, max: 100),
    },
  ),
  GameRegistryEntry(
    module: 'catch_gifts',
    packageName: 'cg_game_catch_gifts',
    load: () async {
      await game_catch_gifts.loadLibrary();
      return game_catch_gifts.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 2460),
      'caught': ResultField(type: 'int', min: 0, max: 200),
      'hits': ResultField(type: 'int', min: 0, max: 5),
    },
  ),
  GameRegistryEntry(
    module: 'code_breaker',
    packageName: 'cg_game_code_breaker',
    load: () async {
      await game_code_breaker.loadLibrary();
      return game_code_breaker.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 3000),
      'correct': ResultField(type: 'int', min: 0, max: 20),
      'answered': ResultField(type: 'int', min: 0, max: 20),
    },
  ),
  GameRegistryEntry(
    module: 'elf_tap',
    packageName: 'cg_game_elf_tap',
    load: () async {
      await game_elf_tap.loadLibrary();
      return game_elf_tap.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 4020),
      'caught': ResultField(type: 'int', min: 0, max: 210),
      'missed': ResultField(type: 'int', min: 0, max: 210),
      'wrong': ResultField(type: 'int', min: 0, max: 210),
      'avg_reaction_ms': ResultField(type: 'int', min: 0, max: 4000),
    },
  ),
  GameRegistryEntry(
    module: 'jewel_pop',
    packageName: 'cg_game_jewel_pop',
    load: () async {
      await game_jewel_pop.loadLibrary();
      return game_jewel_pop.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 75000),
      'moves': ResultField(type: 'int', min: 0, max: 1000),
      'best_combo': ResultField(type: 'int', min: 0, max: 60),
      'pieces': ResultField(type: 'int', min: 0, max: 30000),
    },
  ),
  GameRegistryEntry(
    module: 'memory_cards',
    packageName: 'cg_game_memory_cards',
    load: () async {
      await game_memory_cards.loadLibrary();
      return game_memory_cards.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 1900),
      'matched': ResultField(type: 'int', min: 0, max: 10),
      'misses': ResultField(type: 'int', min: 0, max: 1000),
    },
  ),
  GameRegistryEntry(
    module: 'santa_run',
    packageName: 'cg_game_santa_run',
    load: () async {
      await game_santa_run.loadLibrary();
      return game_santa_run.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 4700),
      'distance': ResultField(type: 'int', min: 0, max: 2600),
      'gifts': ResultField(type: 'int', min: 0, max: 130),
      'hits': ResultField(type: 'int', min: 0, max: 5),
    },
  ),
  GameRegistryEntry(
    module: 'snow_maze',
    packageName: 'cg_game_snow_maze',
    load: () async {
      await game_snow_maze.loadLibrary();
      return game_snow_maze.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 1350),
      'gifts': ResultField(type: 'int', min: 0, max: 6),
      'keys': ResultField(type: 'int', min: 0, max: 3),
      'has_key': ResultField(type: 'int', min: 0, max: 1),
      'escaped': ResultField(type: 'int', min: 0, max: 1),
      'time_left': ResultField(type: 'int', min: 0, max: 200),
    },
  ),
  GameRegistryEntry(
    module: 'spot_diff',
    packageName: 'cg_game_spot_diff',
    load: () async {
      await game_spot_diff.loadLibrary();
      return game_spot_diff.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 1000),
      'found': ResultField(type: 'int', min: 0, max: 8),
      'wrong': ResultField(type: 'int', min: 0, max: 1000),
      'hints': ResultField(type: 'int', min: 0, max: 5),
    },
  ),
  GameRegistryEntry(
    module: 'typing_magic',
    packageName: 'cg_game_typing_magic',
    load: () async {
      await game_typing_magic.loadLibrary();
      return game_typing_magic.createGame;
    },
    resultSchema: {
      'score': ResultField(type: 'int', min: 0, max: 1000),
      'correct': ResultField(type: 'int', min: 0, max: 15),
      'answered': ResultField(type: 'int', min: 0, max: 15),
      'accuracy': ResultField(type: 'int', min: 0, max: 100),
    },
  ),
]);
