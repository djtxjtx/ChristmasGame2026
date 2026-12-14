# bell_memory (루돌프의 종소리 기억하기) — legacy 동등성

## 확인 방법 (5개 게임 공통)

1. **규칙을 화면과 떼어 Dart 로 한 줄씩 옮김** — `lib/src/*_sim.dart` (화면 없음). legacy `Math.random()` 을 쓰는 자리·순서를
   그대로 지키고(`Math.floor(r*n)`, 뒤에서부터 섞기, `||` 기본값, `Math.round` 등), 시간은 `ctx.elapsed`(일시정지 동안 멈춤).
2. **legacy 를 실제 Chromium 에서 실행** — `tool/legacy_equivalence/driver.mjs` 가 `legacy_python/games/<모듈>/game.js·game.css`
   를 고치지 않고 불러와 legacy framework 와 같은 모양의 ctx 를 주고, 시계를 손으로 돌린다(프레임마다 dt = 1/60초).
   `Math.random` 은 시드 고정 mulberry32 로 바꾼다. 게임별 '정책'(`test/equivalence/gen_legacy.mjs`)이 legacy 디버그 창구
   (`window.__xxxDebug`)·DOM 을 보고 실제 DOM 이벤트(pointerdown·click·input·composition·keydown)를 넣으며, 넣은 입력을
   프레임 번호와 함께 기록한다 → `test/equivalence/legacy_results.json`.
3. **설정값** — 시나리오마다 legacy 서버 코드(`legacy_python/app` 의 settings·levels, `tool/legacy_equivalence/settings.py`)로
   lv1~lv6 × normal/assist/challenge 18가지 실제 설정을 계산해 기록하고, Dart(`game_kit` rules `effectiveSettings`+`applyMode`)
   계산값과 같은지 시나리오마다 확인.
4. **Dart 에서 다시 실행** — `test/equivalence_test.dart` 가 같은 시드의 mulberry32(비트 단위로 같음)·같은 설정으로 sim 을 만들고
   같은 프레임에 같은 입력을 넣어 **결과 JSON 전체 · 끝난 프레임 번호**(+ 게임별 중간 상태)가 legacy 와 같은지 비교하고,
   결과가 manifest 검증 규칙(서버와 같은 규칙, `validateResult`)을 통과하는지 확인.
5. **화면(위젯) 테스트** — `test/<모듈>_test.dart`: 프레임워크(GameHost) 안에서 320×568 화면으로 끝까지 플레이 → 결과 키 =
   result_schema, 가짜 서버 검증 통과, 별 개수, 터치 크기.
6. **하네스 봇** — `e2e/bot.mjs` + `tool/game_harness/e2e/bot_runner.mjs`: release 웹 빌드를 Playwright Chromium 터치 에뮬레이션
   (320·430px, deviceScaleFactor 2)으로 끝까지 플레이. 백그라운드(visibilitychange) → 자동 일시정지 · 시계·HUD 정지 · [계속하기]
   48px 이상 · 다시 흐름, 결과 키·독립 JS 검증·하네스 가짜 서버 검증·제출 정확히 1번·가로 스크롤 없음.

다시 만들기: `cd packages/games/<모듈> && NODE_PATH=$(npm root -g) node test/equivalence/gen_legacy.mjs && flutter test`

## 이 게임

| 항목 | 내용 |
|---|---|
| 규칙 사본 | `lib/src/bell_sim.dart` (`BellSim`) — legacy `game.js` 의 설정 범위·라운드 진행(보여 주기 → 입력)·거꾸로/소리 없는 라운드·보조 모드 힌트·점수(라운드 길이×10, 성공 보너스 목숨×30+남은 초) 를 그대로 |
| 화면 | `lib/bell_memory.dart` — 종 격자는 위젯(legacy 도 DOM 버튼). 소리는 `ctx.sound.tone` (triangle, 볼륨 0.25 / 틀림 140Hz sawtooth), [시작하기] 터치 뒤에만. 소리 끄기 = legacy 와 같은 `localStorage xmas_bell_mute` |
| 시나리오 | 72개 = 18(lv×모드) × 4가지 플레이: 실수 없음 / 가끔 실수 + 보여 주는 중 누르기 + 일시정지 / 실수 많음(목숨 다 씀) / 아주 느림(시간 초과) |
| legacy 입력 | 종 누르기 1,695번, 일시정지·계속 18번씩 (36개는 성공, 36개는 목숨·시간으로 실패) |
| 비교 | 결과 JSON 6개 키 전부, 끝난 프레임, 서버 설정값, 검증 규칙 통과 |
| 결과 | **72/72 같음** (`flutter test test/equivalence_test.dart`) |
| 그 밖의 테스트 | legacy `tests/test_api.py::test_bell_validation_all_levels_and_modes` 를 Dart 로 옮김(모든 단계·모드에서 빠른 정상 기록 통과·불가능한 기록 거부·별 2개 이상), 화면 끝까지 플레이 lv1·lv3·lv6 (성공, 실수 0, 별 ≥2) |

## legacy 와 다른 점
- 이모지(🔔 등 종 그림·🔊🔇)는 Twemoji PNG(CC BY 4.0, `assets/emoji/`, 128px 14개)로 그린다 (Flutter Web 컬러 이모지 글꼴을 받지 않기 위해).
- 종 격자 크기 계산은 legacy `layout()` 와 같은 규칙(2~3열, 최소 72px / 큰 터치 96px, 최대 150px)이지만 Flutter 위젯 배치라 px 단위로 아주 조금 다를 수 있음.
- 규칙·점수·결과는 다른 점 없음.

## 하네스 봇 (E2E, Chromium 터치 에뮬레이션)
`tool/game_harness` release 빌드(`flutter build web --release --no-web-resources-cdn`)를 `e2e/bot_runner.mjs --module bell_memory` 로 실행
(봇: `packages/games/bell_memory/e2e/bot.mjs`). 사람처럼 화면 좌표를 손가락으로 누르고(Playwright touchscreen / CDP touch), 게임마다
중간에 백그라운드 일시정지(visibilitychange) 시험, 결과 화면·result_schema 키·manifest 검증 규칙(독립 JS)·하네스 가짜 서버 검증·제출 1번·가로 스크롤 없음을 확인.
에뮬레이션이며 실기기 시험이 아니다.

| 실행 | 화면 | 결과 | 활동 시간 |
|---|---|---|---|
| w320-lv3 | 320×568 | score 401, rounds 5, max_len 7, lives_left 2, success 1, mistakes 1 | 53.1초 |
| w430-lv1-assist | 430×932 | score 355, rounds 4, max_len 5, lives_left 2, success 1, mistakes 1 | 44.6초 |
| w320-lv6-challenge | 320×568 | score 568, rounds 7, max_len 10, lives_left 1, success 1, mistakes 1 | 68.6초 |

실패 0건.

## deferred 조각 크기 (release, gzip -9)
이 게임을 열 때 받는 deferred 조각 합계 **15.4 KB** (이 게임만 쓰는 조각 7.1 KB + 다른 게임과 같이 쓰는 조각 8.3 KB) — 한도 300 KB 이하.
그림 assets 63.4 KB (PNG, 이미 압축됨; 처음 쓸 때 받음). main.dart.js 는 gzip 555.6 KB (모든 게임 공통, 이 게임 몫 아님).

## 실기기
실제 Android Chrome / Samsung Internet / iPhone Safari 에서 소리·터치·진동: **미검증** (Chromium 터치 에뮬레이션만 확인).
