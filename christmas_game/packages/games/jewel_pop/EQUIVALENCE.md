# jewel_pop (크리스마스 보석 팡) — legacy 동등성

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
| 규칙 사본 | `lib/src/jewel_sim.dart` (`JewelSim`) — 판 만들기(처음부터 터지지 않게)·밀기/누르고 옆 칸 누르기·틀린 이동 되돌리기·연쇄·콤보 점수·움직일 수 없으면 섞기·5초 쉬면 힌트·시간 끝 처리 |
| 화면 | `lib/jewel_pop.dart` — CustomPainter. 장식 6종은 legacy canvas `drawPiece` 를 Path 로 옮겨 `ui.Picture` 로 캐시(이모지·글꼴 없음). 칸 크기 = floor(min(가로/N, 세로/N, 큰 터치 80 / 64)), 최소 36 |
| 시나리오 | 54개 = 18 × 3가지 플레이: 가장 많이 터지는 이동만 빠르게(밀기) / 섞어서(누르고 옆 칸·틀린 이동·오래 쉬기·일시정지) / 느리고 무작위 |
| legacy 입력 | pointerdown 3,085 · pointermove 4,934 · pointerup 3,085 · 일시정지 13 (실제 좌표로 넣음 → Dart 도 같은 좌표·같은 칸 크기) |
| 비교 | 결과 JSON(score·moves·best_combo·pieces), 끝난 프레임, 설정값, 검증 규칙 |
| 결과 | **54/54 같음** (legacy 가 멈춰 결과를 못 낸 1개는 아래 참고) |
| 그 밖의 테스트 | 화면 끝까지 플레이 lv1·lv3·lv6 (결과 검증 통과) |

## legacy 버그 수정 (의도적으로 다름)
legacy `step()` 에서 **틀린 이동을 되돌리는 중('back')** 이나 **섞는 중('shuffle')** 에 시간이 끝나면 상태가 idle 로만 바뀌고
`ctx.complete()` 를 다시 부르지 않아 **게임이 끝나지 않고 멈춘다** (결과 제출 안 됨). 시나리오 `lv5/normal#1` 이 이 경우다.
Dart 판은 그 자리에서 끝낸다(`_finish()`). 테스트는 이 시나리오에서 Dart 결과가 legacy 가 멈춘 순간의 `submit()` 값
(`stuckResult`)과 같은지 확인한다 — 점수는 같고, 끝나는 것만 다르다.

## 그 밖에 다른 점
- 🔄(섞기 안내) 이모지는 Twemoji PNG 1개.
- 규칙·점수·결과는 위 버그 수정 말고 다른 점 없음.

## 하네스 봇 (E2E, Chromium 터치 에뮬레이션)
`tool/game_harness` release 빌드(`flutter build web --release --no-web-resources-cdn`)를 `e2e/bot_runner.mjs --module jewel_pop` 로 실행
(봇: `packages/games/jewel_pop/e2e/bot.mjs`). 사람처럼 화면 좌표를 손가락으로 누르고(Playwright touchscreen / CDP touch), 게임마다
중간에 백그라운드 일시정지(visibilitychange) 시험, 결과 화면·result_schema 키·manifest 검증 규칙(독립 JS)·하네스 가짜 서버 검증·제출 1번·가로 스크롤 없음을 확인.
에뮬레이션이며 실기기 시험이 아니다.

| 실행 | 화면 | 결과 | 활동 시간 |
|---|---|---|---|
| w320-lv3 | 320×568 | score 2240, moves 38, best_combo 4, pieces 219 | 64.8초 |
| w430-lv1-assist | 430×932 | score 1680, moves 29, best_combo 5, pieces 164 | 87.5초 |
| w320-lv6-challenge | 320×568 | score 1510, moves 36, best_combo 2, pieces 136 | 52.5초 |

실패 0건.

## deferred 조각 크기 (release, gzip -9)
이 게임을 열 때 받는 deferred 조각 합계 **20.0 KB** (이 게임만 쓰는 조각 10.5 KB + 다른 게임과 같이 쓰는 조각 9.5 KB) — 한도 300 KB 이하.
그림 assets 3.5 KB (PNG, 이미 압축됨; 처음 쓸 때 받음). main.dart.js 는 gzip 555.6 KB (모든 게임 공통, 이 게임 몫 아님).

## 실기기
실제 휴대폰의 밀기 감도·두 손가락 무시: **미검증** (Chromium 터치 에뮬레이션·CDP 터치로만 확인).
