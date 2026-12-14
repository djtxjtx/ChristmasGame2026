// ============================================================================
//  PLAY HOST SEAM — `/#/play/<id>` 의 유일한 연결 지점
// ============================================================================
//  packages/game_kit 의 GameHost 를 이 파일에서만 붙인다. 소개(그림 카드)·카운트다운·게임·일시정지·결과·
//  안내 화면, 세션·제출·재전송·백그라운드 일시정지는 모두 GameHost(프레임워크)가 한다.
//  이 파일이 하는 일:
//    1) [ApiGameBackend] — legacy framework.js 와 같은 주소·JSON 으로 서버와 통신 (같은 출처 fetch)
//    2) GameChrome 연결 — 게임 조작 중(카운트다운·플레이·저장 중)에는 공지 띠·🙋 도와주세요·홍보가 없다.
//       공지 띠는 소개·결과·안내 화면의 맨 위, 일시정지 화면 안(이유 아래)에 보인다 (legacy notice_bar.js 와 같은 자리).
//       홍보는 framework 슬롯(game_intro = 소개 화면 아래, game_result = 결과 화면 아래)뿐이다 (legacy play.html 과 같음).
//    3) 앱 쪽 연결 — 로그인 필요 → 로그인 화면(다시 이 미션으로), 나가기 → 지도(관리자 미리보기는 /admin),
//       도움말 언어(ko/ru/zh), 이모지 그림·한글 글꼴(CGText), 저사양 모드, 휴대폰을 눕히면 게임 일시정지.
//    4) `?debug=1` 일 때만 window.cgHarness (자동 검사가 게임 상태를 읽는 창구, 읽기 전용)
// ============================================================================
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../api.dart';
import '../env.dart';
import '../generated/game_registry.g.dart';
import '../nav.dart';
import '../state.dart';
import '../text/cg_text.dart';
import '../text/emoji.dart';
import '../text/fonts.dart';
import '../ui/notice_bar.dart';
import '../ui/promo.dart';

class PlayRoute extends ConsumerStatefulWidget {
  const PlayRoute({super.key, required this.gameId, this.preview = false, this.difficulty, this.mode});
  final String gameId;
  final bool preview;
  final String? difficulty;
  final String? mode;
  @override
  ConsumerState<PlayRoute> createState() => _PlayRouteState();
}

class _PlayRouteState extends ConsumerState<PlayRoute> {
  static final ApiGameBackend _backend = ApiGameBackend();
  late final ValueNotifier<String> _lang = ValueNotifier(ref.read(helpLangProvider));
  GameChrome _chrome = const GameChrome(GamePhase.loadingInfo);
  GameSessionController? _c;

  @override
  void initState() {
    super.initState();
    Env.setTitle('미션 - 크리스마스 미션');
  }

  @override
  void dispose() {
    appContainer.read(playingProvider.notifier).set(false);
    _lang.dispose();
    if (identical(_debugController, _c)) _debugController = null;
    super.dispose();
  }

  void _onPhase(GameChrome ch) {
    // 공지 띠·진동은 게임 조작 중 막는다 (playingProvider). 일시정지·결과·소개·안내에서는 다시 보인다.
    appContainer.read(playingProvider.notifier).set(ch.inGameplay);
    if (ch.phase == GamePhase.playing) Env.debugMark('play_started', widget.gameId);
    if (ch.phase == GamePhase.result) Env.debugMark('play_result', widget.gameId);
    final name = _c?.gameInfo['name'];
    if (name is String && name.isNotEmpty) Env.setTitle('$name - 크리스마스 미션');
    if (mounted) setState(() => _chrome = ch);
  }

  void _exit() => goPath(context, widget.preview ? '/admin' : '/map');

  /// 휴대폰을 눕히면(세로 전용 게임) 앱의 '세로로 돌려 주세요' 안내가 덮으므로 게임을 멈춘다.
  void _checkRotation(Size size) {
    final c = _c;
    if (c == null) return;
    final phoneLandscape = size.width > size.height && size.shortestSide < 500 && Env.maxTouchPoints > 0;
    final orient = (c.gameInfo['orientation'] ?? 'portrait').toString();
    if (phoneLandscape && orient == 'portrait' && (c.phase == GamePhase.playing || c.phase == GamePhase.countdown)) {
      c.pause('화면이 가로로 돌아가서 게임이 멈췄어요');
    }
  }

  Widget _help(BuildContext context, GamePhase phase) {
    final screen = switch (phase) { GamePhase.paused => 'pause', GamePhase.result => 'result', _ => 'intro' };
    final box = TeacherHelpBox(screen: screen, dark: true);
    // 일시정지 화면: 공지 띠도 여기(일시정지 안내 안)에 넣는다.
    if (phase == GamePhase.paused) {
      return SizedBox(
        width: 300,
        child: Column(mainAxisSize: MainAxisSize.min, children: [const NoticeBanner(where: 'pause'), box]),
      );
    }
    return box;
  }

  final _hostKey = GlobalKey(debugLabel: 'GameHost');

  @override
  Widget build(BuildContext context) {
    ref.listen(helpLangProvider, (_, v) => _lang.value = v);
    final size = MediaQuery.sizeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _checkRotation(size);
    });
    final lowFx = ref.watch(lowFxProvider) || Env.lowFx;
    final host = GameHost(
      // 공지 띠가 생기고 없어질 때(위젯 트리 모양이 바뀜) GameHost 가 새로 만들어지지 않게 — 새로 만들면 정보를 다시 받고
      // 단계가 바뀌어 공지 띠가 또 바뀌는 무한 반복이 된다.
      key: _hostKey,
      gameId: widget.gameId,
      preview: widget.preview,
      difficulty: widget.difficulty,
      mode: widget.mode,
      backend: _backend,
      registry: gameRegistry,
      onExit: _exit,
      onLoginRequired: () => goPath(context, loginPath('/play/${widget.gameId}'), replace: true),
      onPhaseChanged: _onPhase,
      helpButtonBuilder: _help,
      // 홍보: framework 슬롯(소개·결과 화면)만. GameHost 가 미리보기에서는 부르지 않는다.
      slotBuilder: (_, slot) => PromoSlot(slot),
      textBuilder: (t, style, align, maxLines, overflow) =>
          CGText(t, style: style, textAlign: align, maxLines: maxLines, overflow: overflow, domFallback: maxLines == null),
      emojiBuilder: (e, size) => Emoji(e, size: size),
      helpLang: _lang,
      lowFx: lowFx ? true : null,
      fontFamily: kFontFamily,
      onController: (c) {
        _c = c;
        if (_debugEnabled) _installDebugBridge(c);
      },
    );
    // 소개·결과·안내 화면: 공지 띠를 화면 맨 위에 (게임 영역 밖). 조작 중·일시정지 중에는 여기 없음.
    final topNotice = _chrome.phase == GamePhase.intro || _chrome.phase == GamePhase.result || _chrome.phase == GamePhase.message;
    final hasNotice = topNotice && ref.watch(noticeProvider).current != null;
    if (!hasNotice) return host;
    final where = switch (_chrome.phase) { GamePhase.result => 'result', GamePhase.message => 'message', _ => 'intro' };
    return ColoredBox(
      color: CgColors.bg,
      child: Column(children: [
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: NoticeBanner(where: where, margin: const EdgeInsets.only(top: 4))),
          ),
        ),
        Expanded(child: MediaQuery.removePadding(context: context, removeTop: true, child: host)),
      ]),
    );
  }
}

// ---------------------------------------------------------------- 서버 통신

/// legacy `static/student/js/framework.js` 와 같은 주소·JSON. 응답 Map 에 `_status` 를 넣고(Api.call),
/// 서버가 응답하지 않으면(오프라인·시간 초과) [GameBackendException] → 프레임워크가 2·4·6…15초 간격으로 재전송.
class ApiGameBackend implements GameBackend {
  ApiGameBackend({this.timeout = const Duration(seconds: 15)});
  final Duration timeout;

  /// 마지막 제출 응답 (자동 검사 창구용)
  Map<String, dynamic>? lastSubmitResponse;
  int submitCalls = 0;

  Future<Map<String, dynamic>> _call(String method, String url, {Object? body, bool keepalive = false}) async {
    try {
      return await Api.call(method, url, body: body, keepalive: keepalive).timeout(timeout);
    } on TimeoutException {
      throw GameBackendException('시간 초과: $url');
    } on ApiError {
      rethrow;
    } catch (e) {
      // fetch 거부(오프라인·연결 끊김)
      throw GameBackendException('연결 실패: $url');
    }
  }

  @override
  Future<Map<String, dynamic>> info(String gameId, {bool preview = false, String? difficulty, String? mode}) {
    final id = Uri.encodeComponent(gameId);
    final q = <String>[
      if (preview) 'preview=1',
      if (preview && difficulty != null && difficulty.isNotEmpty) 'difficulty=${Uri.encodeQueryComponent(difficulty)}',
      if (preview && mode != null && mode.isNotEmpty) 'mode=${Uri.encodeQueryComponent(mode)}',
    ];
    return _call('GET', '/api/play/$id/info${q.isEmpty ? '' : '?${q.join('&')}'}');
  }

  @override
  Future<Map<String, dynamic>> start(Map<String, dynamic> body) => _call('POST', '/api/session/start', body: body);

  @override
  Future<Map<String, dynamic>> pause(String sessionId) =>
      _call('POST', '/api/session/pause', body: {'session_id': sessionId}, keepalive: true);

  @override
  Future<Map<String, dynamic>> resume(String sessionId) => _call('POST', '/api/session/resume', body: {'session_id': sessionId});

  @override
  Future<Map<String, dynamic>> submit(Map<String, dynamic> item) async {
    submitCalls++;
    final r = await _call('POST', '/api/session/submit', body: item);
    lastSubmitResponse = r;
    return r;
  }

  @override
  Future<Map<String, dynamic>> abandon(String sessionId) =>
      _call('POST', '/api/session/abandon', body: {'session_id': sessionId}, keepalive: true);
}

// ---------------------------------------------------------------- 자동 검사 창구 (?debug=1 일 때만)

bool get _debugEnabled => Uri.base.queryParameters['debug'] == '1';
GameSessionController? _debugController;
bool _bridgeInstalled = false;

/// 화면에 그려진 글자(CGText)·Semantics 라벨과 화면 좌표 — 접근성(semantics) 트리를 켜지 않은 보통 상태에서도
/// 자동 검사가 버튼·공지 띠·홍보 슬롯을 찾고 누를 수 있게 한다 (휴대폰 실제 경로 = semantics 꺼짐).
List<Map<String, Object?>> _debugUiNodes() {
  final out = <Map<String, Object?>>[];
  void add(Element e, String label, {bool button = false}) {
    final ro = e.renderObject;
    if (ro is! RenderBox || !ro.attached || !ro.hasSize || ro.size.isEmpty) return;
    final o = ro.localToGlobal(Offset.zero);
    out.add({'l': label, if (button) 'b': true, 'r': [o.dx, o.dy, ro.size.width, ro.size.height]});
  }

  void visit(Element e) {
    final w = e.widget;
    if (w is Offstage && w.offstage) return;
    if (w is Visibility && !w.visible) return;
    if (w is Opacity && w.opacity == 0) return;
    if (w is CGText) add(e, w.text);
    if (w is Semantics && w.properties.label != null && w.properties.label!.isNotEmpty) {
      add(e, w.properties.label!, button: w.properties.button == true);
    }
    e.visitChildren(visit);
  }

  final root = WidgetsBinding.instance.rootElement;
  if (root != null) visit(root);
  return out;
}

/// window.cgHarness — tool/game_harness 와 같은 이름·모양(phase, elapsed, targets, hud, settings, submitItem, result …).
/// 읽기 전용이며 `?debug=1` 주소로 열었을 때만 만든다. 게임 봇(packages/games/*/e2e/bot.mjs)이 그대로 쓴다.
void _installDebugBridge(GameSessionController c) {
  _debugController = c;
  if (_bridgeInstalled) return;
  _bridgeInstalled = true;
  final o = JSObject();
  void fn(String name, String Function() f) => o.setProperty(
      name.toJS,
      (() {
        try {
          return f().toJS;
        } catch (e) {
          return ''.toJS;
        }
      }).toJS);
  GameSessionController x() => _debugController!;
  final be = _PlayRouteState._backend;
  fn('phase', () => _debugController == null ? 'none' : x().phase.name);
  fn('elapsed', () => x().clock.elapsed.toStringAsFixed(3));
  fn('targets', () => jsonEncode([for (final t in x().debugTargetsGlobal()) [t.dx, t.dy]]));
  fn('hud', () => jsonEncode({'score': x().hud.value.score, 'time': x().hud.value.time, 'text': x().hud.value.text}));
  fn('settings', () => jsonEncode(x().ctx?.settings ?? x().session?['settings']));
  fn('submitItem', () => jsonEncode(x().lastSubmitItem));
  fn('result', () => jsonEncode(be.lastSubmitResponse));
  fn('submitCalls', () => '${be.submitCalls}');
  fn('problems', () => jsonEncode(x().resultProblems));
  fn('pending', () => '${x().queue.length}');
  fn('session', () => jsonEncode(x().session?['session_id']));
  fn('cards', () => '${x().howtoCards.length}');
  fn('demo', () => '${x().demoVisible.value}');
  fn('module', () => '${x().gameInfo['module'] ?? ''}');
  fn('ui', () => jsonEncode(_debugUiNodes()));
  globalContext.setProperty('cgHarness'.toJS, o);
  if (kDebugMode) debugPrint('cgHarness 설치');
}
