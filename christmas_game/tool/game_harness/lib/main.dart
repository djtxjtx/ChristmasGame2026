/// 미니게임 단독 실행 하네스 (legacy tools/harness.html 의 Flutter 판).
///
///   flutter run -d chrome --web-browser-flag=--touch-events   (tool/game_harness 에서)
///   또는 flutter build web --release --no-web-resources-cdn 후 build/web 을 아무 정적 서버로.
///
/// 주소 예: `/?module=_template&level=lv3&mode=normal`
///   module   게임 모듈 (기본 _template)
///   level    lv1~lv6 (legacy 의 difficulty 도 됨, 기본 lv1)
///   mode     normal | assist | challenge
///   seed     난수 시드 고정        lowfx=1  저사양 모드       lang=ru|zh  카드 번역 줄
///   shift=1  '한 단계 쉽게/어렵게' 버튼 보이기     countdown=0  카운트다운 생략
///   offline=N  처음 N번의 결과 제출을 연결 실패로 (재전송 확인)
///
/// 가짜 서버(FakeBackend)가 서버와 같은 규칙으로 결과를 검증하고 결과 JSON 을 아래 칸에 보여 준다.
library;

import 'dart:convert';

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

import 'fake_backend.dart';
import 'js_bridge.dart';
import 'src/generated/game_manifests.g.dart';
import 'src/generated/game_registry.g.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 자동 테스트가 버튼을 이름으로 찾을 수 있도록 접근성 트리를 켠다 (하네스 전용).
  SemanticsBinding.instance.ensureSemantics();
  runApp(const HarnessApp());
}

class _FlakyBackend extends FakeBackend {
  _FlakyBackend({required super.manifest, required super.level, super.mode, super.allowShift, super.onLog, this.failSubmits = 0});
  int failSubmits;
  @override
  Future<Map<String, dynamic>> submit(Map<String, dynamic> item) async {
    if (failSubmits > 0) {
      failSubmits--;
      onLog?.call('POST /api/session/submit → (연결 실패 흉내)');
      throw GameBackendException('offline (harness)');
    }
    return super.submit(item);
  }
}

class HarnessApp extends StatefulWidget {
  const HarnessApp({super.key});
  @override
  State<HarnessApp> createState() => _HarnessAppState();
}

class _HarnessAppState extends State<HarnessApp> {
  final q = Uri.base.queryParameters;
  late final String module = q['module'] ?? '_template';
  late final String level = levelKeys.contains(q['level'] ?? q['difficulty']) ? (q['level'] ?? q['difficulty'])! : 'lv1';
  late final String? mode = q['mode'];
  final List<String> _log = [];
  FakeBackend? backend;
  GameSessionController? controller;
  String? error;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    final text = gameManifests[module];
    if (text == null || gameRegistry[module] == null) {
      error = "모듈 '$module' 이 하네스에 없습니다. 있는 모듈: ${gameRegistry.modules.join(', ')}\n"
          '(새 게임이면 dart run tool/gen_game_registry.dart 후 다시 빌드)';
      return;
    }
    backend = _FlakyBackend(
      manifest: GameManifest.parse(text),
      level: level,
      mode: mode,
      allowShift: q['shift'] == '1',
      failSubmits: int.tryParse(q['offline'] ?? '') ?? 0,
      onLog: (line, {json}) {
        // ignore: avoid_print
        print(json == null ? 'CG $line' : 'CG $line ${jsonEncode(json)}');
        if (!mounted) return;
        setState(() {
          _log.insert(0, json == null ? line : '$line\n${const JsonEncoder.withIndent(' ').convert(json)}');
          if (_log.length > 30) _log.removeLast();
        });
      },
    );
    installBridge(() => controller!, backend!);
  }

  @override
  Widget build(BuildContext context) {
    return WidgetsApp(
      title: '게임 하네스',
      color: const Color(0xFF0F2A45),
      debugShowCheckedModeBanner: false,
      builder: (context, _) => DefaultTextStyle(
        style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 14),
        child: Container(
          color: const Color(0xFF111111),
          child: error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(16), child: Text(error!)))
              : Column(children: [
                  Container(
                    height: 32,
                    color: const Color(0xFF222222),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(children: [
                      Expanded(
                        child: Text('🧪 $module [$level${mode != null ? '·$mode' : ''}]',
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                      ),
                      GestureDetector(
                        onTap: () => setState(() => _gen++),
                        child: const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('⟳ 처음부터', style: TextStyle(fontSize: 13))),
                      ),
                    ]),
                  ),
                  Expanded(
                    child: GameHost(
                      key: ValueKey(_gen),
                      gameId: module,
                      preview: true,
                      backend: backend!,
                      registry: gameRegistry,
                      difficulty: level,
                      mode: mode,
                      seed: int.tryParse(q['seed'] ?? ''),
                      lowFx: q['lowfx'] == '1' ? true : null,
                      countdownSeconds: double.tryParse(q['countdown'] ?? '') ?? 3,
                      helpLang: ValueNotifier(q['lang'] ?? 'ko'),
                      resultQueue: ResultQueue(MemoryStore()),
                      onController: (c) => controller = c,
                      onExit: () => setState(() => _gen++),
                      onPhaseChanged: (ch) {
                        // ignore: avoid_print
                        print('CG phase ${ch.phase.name} notices=${ch.showNotices} help=${ch.showHelpButton}');
                      },
                    ),
                  ),
                  Container(
                    height: 72,
                    width: double.infinity,
                    color: const Color(0xFF000000),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(4),
                      child: Text(_log.join('\n'), style: const TextStyle(fontSize: 10, color: Color(0xFFB0FFB0), fontFamily: 'monospace')),
                    ),
                  ),
                ]),
        ),
      ),
    );
  }
}
