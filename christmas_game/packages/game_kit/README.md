# cg_game_kit — 미니게임 공통 프레임워크 (v4.0, Flutter)

legacy `static/student/js/framework.js` + `play.html` 을 Flutter 로 옮긴 것이다.
게임은 **`MiniGame` 하나만 구현**하고, 로그인·세션·코인·중복 제출·재전송·백그라운드 처리·
소개/일시정지/결과 화면은 모두 이 패키지가 한다. 게임 하나 때문에 이 패키지를 고쳐야 한다면
구조가 잘못된 것이니 프레임워크를 일반화한다 (CLAUDE.md 규칙 4).

```
packages/game_kit/            ← 이 패키지 (공통 코드, 게임 이름·개수·보상 값 없음)
packages/games/<모듈>/        ← 게임 하나 = Dart 패키지 하나 (cg_game_<모듈>)
    manifest.json             ← v3 와 같은 형식 (서버가 설정값·결과 검증에 씀)
    lib/<모듈>.dart           ← MiniGame createGame()
    assets/                   ← (선택) 게임 전용 그림·소리
    test/                     ← 게임 테스트
packages/games/_template/     ← 견본 게임 (새 게임은 이것을 복사)
tool/gen_game_registry.dart   ← 코드 생성기 (게임 목록 → deferred import 레지스트리)
tool/game_harness/            ← 게임 단독 실행 하네스 (가짜 서버, 결과 JSON 확인)
apps/student_web/lib/src/generated/game_registry.g.dart   ← 생성물 (손으로 고치지 않음)
```

## 1. 새 게임 만들기 — 패키지 복사 → 코드 생성기 → 빌드

> v3 는 `games/<모듈>/` 폴더만 넣으면 서버가 바로 인식했지만, v4 는 게임이 **앱에 컴파일**되므로
> 게임을 추가·교체하면 **반드시 다시 빌드**해야 한다 (서버 재시작만으로는 바뀌지 않는다).

1. `packages/games/_template` 를 `packages/games/<모듈>` 로 복사한다.
   모듈 이름 = 폴더 이름 = 영문 **소문자·숫자·밑줄**만 (Dart 패키지 이름 규칙. 예: `snow_bowling`).
   `.dart_tool/`·`build/` 가 딸려 왔으면 지운다.
2. 이름 바꾸기 (네 군데):
   - `pubspec.yaml` 의 `name: cg_game__template` → `name: cg_game_<모듈>`
   - `lib/_template.dart` → `lib/<모듈>.dart` (안의 `createGame()` 이름은 그대로)
   - `manifest.json` 의 `"module"` → `"<모듈>"` (제목·설명·설정·검증 규칙·그림 카드도 작성)
   - `test/template_test.dart` 의 import 와 `const module`
3. 게임을 만든다 (아래 2~4절). `analysis_options.yaml` 의 `package_names: false` 는 템플릿용이라 지워도 된다.
4. 코드 생성기 (저장소 `christmas_game/` 에서):
   ```bash
   dart run tool/gen_game_registry.dart     # 레지스트리·앱 pubspec·workspace 목록 갱신
   flutter pub get
   ```
5. 단독 실행으로 확인 (5절 하네스) → `flutter test` (게임 패키지 폴더에서).
6. 학생 웹을 다시 빌드·배포한다. 그 다음은 v3 와 같다: 관리자 화면 → 미니게임 관리 → 게임 추가(모듈 선택) →
   테스트 플레이 → 켜기 → NFC 태그 연결.

공통 코드(`packages/game_kit`, `apps/student_web` 의 화면 코드)는 손으로 고치지 않는다.
생성기가 고치는 곳은 `# BEGIN/END GENERATED GAME PACKAGES` 블록과 `lib/src/generated/` 뿐이다.
CI 에서는 `dart run tool/gen_game_registry.dart --check` 로 생성물이 최신인지 확인한다(다르면 종료 코드 1).

게임을 **빼려면** 패키지 폴더를 지우거나(관리자 화면의 기록은 games.id 기준이라 그대로 남는다)
`pubspec.yaml` 을 지워 manifest 만 남긴 뒤 생성기를 다시 돌린다.

## 2. 게임 인터페이스 — `MiniGame`

```dart
import 'package:cg_game_kit/cg_game_kit.dart';
import 'package:flutter/widgets.dart';

MiniGame createGame() => SnowBowling();     // 이 이름은 고정 (생성기가 부른다)

class SnowBowling extends MiniGame {
  late GameContext ctx;
  int score = 0;

  @override
  Future<void> load(GameContext ctx) async { this.ctx = ctx; ctx.hud(score: 0, time: ctx.setting('time_limit')); }

  @override
  void start() {
    ctx.loop((dt) {                           // 일시정지·백그라운드에서 자동 정지
      final left = ctx.setting('time_limit') - ctx.elapsed;
      ctx.hud(time: left);
      if (left <= 0) ctx.finish(score, {'pins': pins});   // 키 = manifest result_schema
    });
  }

  @override
  void end() {}                               // 여러 번 불려도 안전하게

  @override
  Widget build(BuildContext context) => GameTouchArea(
        enabled: () => ctx.isPlaying,
        onSwipe: (dir) { /* ... */ },
        child: CustomPaint(painter: MyPainter(repaint: ctx.frame), size: Size.infinite),
      );
}
```

| 단계 | 누가 | 할 일 |
|---|---|---|
| `load(ctx)` | 프레임워크 | `ctx` 보관, 준비 계산, HUD 초기값. 시계는 아직 멈춤 |
| (카운트다운 3·2·1) | 프레임워크 | 이 동안 게임 시계·루프는 멈춰 있다 |
| `start()` | 프레임워크 | 실제 시작. 보통 `ctx.loop` 등록 |
| `pause()` / `resume()` | 프레임워크 | 게임이 따로 가진 자원(AnimationController 등)만 멈추기. `ctx.loop`·타이머·`ctx.elapsed` 는 자동 |
| `ctx.finish(score, {...})` | **게임** | 끝났을 때. 여러 번 불러도 한 번만 처리 |
| `end()` | 프레임워크 | 진행 중단 (멱등) |
| `destroy()` | 프레임워크 | 정리. 결과 화면으로 가기 전에 |
| `build(context)` | 프레임워크 | 게임 화면 (HUD 아래 게임 영역 전체) |

기본 그리기 방식은 **CustomPainter + `ctx.frame`(매 프레임 알림)** 이다. Flame 은 쓰지 않는다.
글꼴·이모지·외부 이미지 없이 `Path` 로 그리면 인터넷 없는 행사장에서도 모든 휴대폰에서 같은 모양이다.

### 하지 말 것
- 로그인·코인·서버 통신·결과 화면·일시정지 화면·"나가기" 버튼을 만들지 않는다.
- `Timer`, `Future.delayed`, `DateTime.now()`, `Stopwatch` 로 게임 시간을 재지 않는다 → `ctx.loop`·`ctx.after`·`ctx.every`·`ctx.elapsed`.
  (서버는 '일시정지를 뺀 시간'으로 결과를 검증한다. 다른 시계를 쓰면 일시정지 뒤 결과가 거부될 수 있다.)
- `dart:math` 의 `Random()` 대신 `ctx.random` (세션마다 시드, 하네스 `?seed=` 로 재현).
- 다른 게임 패키지·`apps/student_web` 를 import 하지 않는다. 외부 URL·CDN·글꼴·협찬 로고 금지.
- PC 키보드 안내 금지. 터치 대상 48px 이상, `ctx.bigTouch`(lv1·보조 모드)면 **64px 이상** (`ctx.minTouch`).

## 3. `GameContext` (legacy `ctx`)

| 이름 | 설명 |
|---|---|
| `settings`, `setting(k)`, `settingInt(k)`, `settingBool(k)` | 이번 판의 설정값. **서버가** 단계(lv1~6)·관리자 수정값·보조/도전 모드를 모두 적용해 `/api/session/start` 로 보낸 값 (legacy 와 같음). 게임은 manifest 기본값을 직접 읽지 않는다 |
| `level`(`lv1`~`lv6`), `levelNum`, `mode`(`normal`·`assist`·`challenge`) | 단계·모드 |
| `bigTouch`, `minTouch` | lv1·보조 모드면 true / 64 (아니면 48) |
| `preview` | 관리자 테스트 플레이 |
| `lowFx` | 저사양 모드 (`localStorage xmas_lowfx=1` 또는 CPU 2코어 이하). 빛 번짐·파티클 줄이기 |
| `elapsed` | 일시정지를 뺀 경과 초 |
| `loop((dt){})` | 매 프레임 (dt 최대 0.05초). 플레이 중에만. 반환값 호출 시 해제 |
| `after(sec, fn)`, `every(sec, fn)` | 게임 시간 타이머 (일시정지 동안 흐르지 않음). `.cancel()` |
| `frame` | 매 프레임 알림 → `CustomPainter(repaint: ctx.frame)` |
| `size`, `width`, `height`, `onResize(fn)` | 게임 영역 크기 (회전·주소창 변화) |
| `hud(score:, time:, text:)` | 상단 점수·남은 시간(올림 표시)·글자. 준 값만 바뀜 |
| `sound.play(Sfx.tap)` / `sound.tone(freq, ms)` | Web Audio 로 만든 짧은 소리. 파일 없음. **사용자가 [시작하기]를 누른 뒤에만**, 일시정지 중 무음 |
| `vibrate(ms)` | 진동 (지원 기기만, iPhone 은 조용히 무시) |
| `random` | `GameRandom` (next·range·nextInt·intBetween·chance·pick·shuffle) |
| `isPlaying`, `isPaused` | 상태 |
| `asset('x.png')` | `packages/cg_game_<모듈>/assets/x.png` (게임 pubspec `flutter: assets:` 에 등록) |
| `finish(score, {..})` | 끝내기 → 제출 → 결과 화면 |
| `setDebugTargets(() => [...])` | (선택) 자동 테스트가 누를 지점. 실제 플레이와 무관 |

입력 도우미: `GameTouchArea(onDown/onMove/onUp/onSwipe, enabled:, allowMultiTouch:)` — Pointer Events 로
**한 손가락만 추적**하고(두 번째 손가락 무시), 손을 뗄 때 24px 이상 움직였으면 스와이프 방향을 준다
(legacy `ctx.onSwipe` 와 같은 규칙). 순수 로직은 `SinglePointerTracker`, `swipeDirection()`.

## 4. 결과 키 = manifest `result_schema`

`ctx.finish(score, {'taps': taps})` 가 만든 `{"score":..,"taps":..}` 가 그대로 `/api/session/submit` 의
`result` 로 간다. 서버는 manifest 의 `result_schema`(형식·범위)와 `validation`
(`max_score`, `min_duration_sec`, `max_duration_sec`, `max_score_per_sec`)으로 검증한다.
- 키 이름·개수를 `result_schema` 와 **똑같이** 맞춘다. `score` 는 필수.
- 생성기가 각 게임의 `result_schema` 를 레지스트리에 넣어 두어, 프레임워크가 보내기 전에 확인한다
  (맞지 않으면 콘솔 경고 + `controller.resultProblems`, 하네스 화면에 표시).
- 같은 규칙의 Dart 사본이 `validateResult()`·`effectiveSettings()`·`applyMode()`·`starsFor()` 에 있다(하네스·테스트용).

## 5. 지연 로딩(deferred) 규칙

- 앱은 게임 패키지를 **직접 import 하지 않는다.** 생성된 `game_registry.g.dart` 만
  `import 'package:cg_game_<모듈>/<모듈>.dart' deferred as game_<모듈>;` 으로 부른다.
  → 학생이 그 게임 화면에서 [시작하기]를 누를 때 그 게임 코드(`main.dart.js_N.part.js`)만 내려받는다.
- 게임 패키지가 쓰는 큰 데이터(단어 목록·맵 등)는 게임 패키지 안에 두어 같은 조각에 들어가게 한다.
  `cg_game_kit` 은 모든 게임이 함께 쓰므로 첫 화면 번들에 들어간다(게임마다 다시 받지 않음).
- 게임 패키지끼리 import 하지 않는다 (서로의 조각이 합쳐진다).
- 측정 (Flutter 3.50.3, `--release`, 템플릿 게임): 게임 조각 `main.dart.js_1.part.js` **8,075 B (gzip 3,782 B)**.

## 6. 학생 웹 연결 — `GameHost` + `GameBackend`

`/#/play/<id>` 에 `GameHost` 하나만 붙인다.

```dart
GameHost(
  gameId: id,                              // DB games.id
  preview: preview,                        // 관리자 테스트 플레이(?preview=1)
  difficulty: difficulty, mode: mode,      // 미리보기 쿼리 (학생은 null)
  backend: const ApiGameBackend(),         // 아래 표의 JSON 그대로 Api.get/post 로
  registry: gameRegistry,                  // lib/src/generated/game_registry.g.dart
  onExit: () => goPath(context, preview ? '/admin' : '/map'),
  onLoginRequired: () => goPath(context, loginPath('/play/$id')),
  onPhaseChanged: (c) => playing.set(!c.showNotices),   // 공지 띠: 소개·일시정지·결과에서만
  helpButtonBuilder: (_, phase) => TeacherHelpBox(screen: phase.name, dark: true),  // 🙋 소개·일시정지·결과·안내에만
  slotBuilder: (ctx, slot) => PromoSlot(slot),           // game_intro / game_result
  textBuilder: (t, style, align, maxLines, overflow) =>  // 이모지 그림 섞어 그리기
      CGText(t, style: style, textAlign: align, maxLines: maxLines, overflow: overflow),
  emojiBuilder: (e, size) => Emoji(e, size: size),
  fontFamily: kFontFamily,
)
```

`GameBackend` 는 legacy 와 **같은 JSON** 을 쓴다. 응답 Map 에 `_status`(HTTP 상태)를 넣고, 서버가 응답하지
않으면 `GameBackendException` 을 던진다 (→ 프레임워크가 2·4·6…15초 간격으로 재전송).

| 메서드 | 요청 |
|---|---|
| `info(id, preview:, difficulty:, mode:)` | `GET /api/play/<id>/info` (+ `?preview=1&difficulty=..`) — v4 서버는 `game.module` 을 함께 준다(없으면 `asset_base`·`entry_url` 의 `/games/<모듈>/` 에서 찾음) |
| `start(body)` | `POST /api/session/start` `{game_id, preview, difficulty, mode, shift}` |
| `pause(sid)` | `POST /api/session/pause` `{session_id}` (keepalive) |
| `resume(sid)` | `POST /api/session/resume` `{session_id}` → `{ok:false, expired:true}` 면 종료 안내 |
| `submit(item)` | `POST /api/session/submit` `{session_id, submit_key, result, client_elapsed}` |
| `abandon(sid)` | `POST /api/session/abandon` `{session_id}` (keepalive) |

`GameChrome`: `showNotices`(공지 띠), `showHelpButton`(🙋, 미리보기 제외), `inGameplay`.
단계(`GamePhase`): loadingInfo → intro → starting → countdown → playing ⇄ paused → ending → result | message.

## 7. 프레임워크가 하는 일 (legacy 와 같은 동작)

- **소개**: 이름·아이콘·단계 배지·관리자 미리보기 안내·소개 영상(`howto_video`)·**그림 설명 카드**
  (`howto_cards`, 손가락 시범 애니메이션: tap·drag·drag-x·swipe(-up/down/left/right)·type, ✕ 카드) ·
  ru/zh 번역 줄(도움말 언어 `xmas_help_lang`, **DOM 텍스트 노드**로 그려 기기 시스템 글꼴 사용) ·
  🔊 설명 듣기(speechSynthesis 지원 기기만) · 보상 안내 · 한 단계 쉽게/어렵게 · 막힌 이유 · 글로 자세히 보기.
- **시작**: 세션 시작 → 게임 코드 지연 로드 → `load` → 3·2·1 → `start` → 첫 동작 카드 손가락 시범
  (lv1·보조 4초, 그 밖 2.5초, 보조 모드는 12초 뒤 한 번 더).
- **일시정지**: ✕(나가기), 페이지 숨김(visibilitychange)·pagehide·blur·앱 수명주기 hidden 이면 자동.
  게임 시계·루프·타이머 정지, 서버 `pause`. [계속하기] → 서버 `resume`(너무 오래 멈췄으면 종료 안내).
  카운트다운 중 멈추면 카운트다운부터 다시. 가로 전용 게임은 세로 화면에서 일시정지.
- **종료·제출**: `end()` → 결과를 **먼저 기기에 보관**(localStorage `xmas_pending_results`, legacy 와 같은 키) →
  전송 → 성공(또는 4xx 응답)이면 보관함에서 지움. 연결 실패·5xx 면 "연결이 끊겼어요. N초 후 다시 보내요…"
  로 재전송(같은 `submit_key` → 서버가 한 번만 지급). 앱을 닫았다 열거나 온라인이 되면 보관함을 다시 보낸다.
  같은 세션은 이 앱에서 한 번만 제출(`SubmitGuard`) + 같은 화면에서 `finish` 중복 무시.
- **결과**: 미션 성공/아쉬워요, 별 3개 애니메이션, 점수, 획득·사용 가능 코인, 완료·남은 미션, 순위 상승(`rank_up`),
  다음 미션 안내, 전체 완료, 미리보기 안내, [미션 지도로]·[다시 도전].
- 공지·홍보·🙋 는 게임 조작 화면에 넣지 않는다 (소개·일시정지·결과·안내 화면에만).

## 8. 하네스·테스트

```bash
cd christmas_game/tool/game_harness
flutter build web --release --no-web-resources-cdn      # canvaskit 를 CDN 이 아닌 build/web 에서 (오프라인 행사장)
python3 -m http.server 8765 -d build/web                # http://localhost:8765/?module=_template&level=lv3&mode=normal
NODE_PATH=$(npm root -g) node e2e/play_template.mjs     # 320px·430px 터치 에뮬레이션으로 끝까지 플레이
cd ../../packages/game_kit && flutter test               # 시계 정지·재전송 큐·중복 제출·결과 키 검증 등
```

하네스 쿼리: `module`, `level`, `mode`, `seed`, `lowfx=1`, `lang=ru|zh`, `shift=1`, `countdown=0`, `offline=N`.
브라우저 콘솔의 `window.cgHarness.phase()/elapsed()/targets()/result()` 로 상태를 볼 수 있다.

> 주의: 학생 웹도 `flutter build web --no-web-resources-cdn` 으로 빌드해야 인터넷 없는 행사장에서 canvaskit 를 받을 수 있다.
