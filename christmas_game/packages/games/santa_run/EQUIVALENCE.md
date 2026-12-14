# santa_run (산타의 눈길 달리기) — legacy 동등성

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
| 규칙 사본 | `lib/src/santa_sim.dart` (`SantaSim`) — 속도·가속·장애물/선물 만들기(난수 순서 그대로)·점프(2단 포함)·슬라이딩·충돌·무적 시간·목숨·거리·점수(거리 + 선물×gift_points) |
| 화면 | `lib/santa_run.dart` — legacy canvas 그림을 CustomPainter 로 옮김. 화면 위쪽 톡 = 점프, [⬇ 슬라이딩] 버튼(112×72, 큰 터치 128×80) 꾹 = 몸 낮추기. lowFx 가 아니면 눈송이 |
| 시나리오 | 54개 = 18 × 3가지 플레이: 잘 뛰는 아이(타이밍 ±0.05초) / 보통(가끔 이르거나 늦음 + 2단 점프 + 일시정지) / 서툰 아이(자주 실수, 슬라이딩 안 함) |
| legacy 입력 | 점프 898 · 슬라이딩 누름 218 / 뗌 213 · 일시정지 18. 결과: 부딪힘 0번 24개, 1~5번 30개 |
| 비교 | 결과 JSON(score·distance·gifts·hits), 끝난 프레임, 설정값, 검증 규칙. 화면 비율(scale)은 legacy 드라이버 화면(360×600)과 같게 |
| 결과 | **54/54 같음** |
| 그 밖의 테스트 | 화면 끝까지 플레이 lv1·lv3·lv6 (점수 = 거리 + 선물×gift_points, 검증 통과) |

## legacy 와 다른 점
- 처음 안내 글·끝 글자(🎉)를 canvas 글자 대신 위젯 글자로 그린다 (🎉 는 Twemoji PNG). 내용·나오는 시각은 같음.
- 슬라이딩 버튼은 canvas 밖 DOM 버튼이던 legacy 와 같이 위젯 버튼(같은 크기, 장애물이 가까우면 깜빡임).
- 규칙·물리·점수·결과는 다른 점 없음.

## 하네스 봇 (E2E, Chromium 터치 에뮬레이션)
`tool/game_harness` release 빌드(`flutter build web --release --no-web-resources-cdn`)를 `e2e/bot_runner.mjs --module santa_run` 로 실행
(봇: `packages/games/santa_run/e2e/bot.mjs`). 사람처럼 화면 좌표를 손가락으로 누르고(Playwright touchscreen / CDP touch), 게임마다
중간에 백그라운드 일시정지(visibilitychange) 시험, 결과 화면·result_schema 키·manifest 검증 규칙(독립 JS)·하네스 가짜 서버 검증·제출 1번·가로 스크롤 없음을 확인.
에뮬레이션이며 실기기 시험이 아니다.

| 실행 | 화면 | 결과 | 활동 시간 |
|---|---|---|---|
| w320-lv3 | 320×568 | score 356, distance 286, gifts 7, hits 1 | 51.2초 |
| w430-lv1-assist | 430×932 | score 305, distance 185, gifts 12, hits 3 | 58.4초 |
| w320-lv6-challenge | 320×568 | score 522, distance 462, gifts 6, hits 1 | 44.7초 |

실패 0건.

## deferred 조각 크기 (release, gzip -9)
이 게임을 열 때 받는 deferred 조각 합계 **18.1 KB** (이 게임만 쓰는 조각 9.4 KB + 다른 게임과 같이 쓰는 조각 8.7 KB) — 한도 300 KB 이하.
그림 assets 7.2 KB (PNG, 이미 압축됨; 처음 쓸 때 받음). main.dart.js 는 gzip 555.6 KB (모든 게임 공통, 이 게임 몫 아님).

## 실기기
실제 휴대폰의 터치 반응 속도·프레임 속도: **미검증**.
