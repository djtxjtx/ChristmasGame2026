# code_breaker (마법의 암호 해독) — legacy 동등성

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
| 규칙 사본 | `lib/src/cb_sim.dart` (`CodeBreakerSim`) — 문제 만들기(계산·그림·숫자 밀기·숫자 규칙·글자 순서 + 문제 은행, 단계 1~6, 난수 순서 그대로), 보기 섞기, `word_choice`, 잠금 0.5초, 정답/오답 표시 0.9/1.6초(일시정지에 맞춰 dt 로 줄어드는 legacy jobs), 점수(100 + 빠르기 보너스 최대 50, 숫자판 +2초·글자 +6초 여유), `norm`(NFC·공백·소문자) |
| 문제 은행 | `questions.json` 을 `lib/src/questions_data.dart` 에 그대로 넣었다(게임 조각 안). 같은지 테스트가 확인 |
| 화면 | `lib/code_breaker.dart` — 위젯: 문제 카드(넘치면 줄임) / 보기 2×2 / 숫자판 4×3 / 글자 입력칸 + [확인] / 정답·오답 표시. 큰 터치(lv1·보조) 64px, 그 외 48px 이상 |
| 시나리오 | 73개 = 18 × 4가지 플레이(빠르고 정확 / 가끔 틀림 + 잠금 중 누르기 + 일시정지 중 누르기 + **한글 조합 중 [확인] → compositionend 뒤 판정** / 많이 틀림 + 빈 칸 확인 + 잘못 누르고 지우기 / 아주 느림 = 시간 초과) + 문제 은행 불러오기 실패 1개 |
| legacy 입력 | 숫자판 691 · 보기 141 · 글자 답 86 · 일시정지 18. 시간 초과 8개 |
| 비교 | **만들어진 문제**(종류·calc 목록, 문제마다 정답·문장·제목·식 줄·보기 순서·입력칸 자리표시), 결과 JSON(score·correct·answered), 끝난 프레임, 설정값, 검증 규칙 |
| 결과 | **73/73 같음** |
| 그 밖의 테스트 | 점수 규칙 표, 모든 단계·모드에서 만점 기록 통과·불가능한 기록 거부, `norm` 의 NFC(첫가끝 → 완성형), 문제 은행 이모지 그림 빠짐 없음, 화면 끝까지 lv1·lv3·lv6 도전·lv2 보조 (보기·숫자판·글자 입력, 한글 조합 중 [확인], 64/48px) |

## 한글 입력(IME) — 구현과 확인

- **입력칸**: Flutter `EditableText` (휴대폰 글자판). Material `TextField` 는 하네스(WidgetsApp, Material 없음)에서 쓸 수 없어
  `EditableText` 를 직접 쓰고, `Semantics(enabled: true)` 로만 바로 감쌌다(EditableText 의 semantics 노드에 합쳐짐 — `textField`·`label`
  을 더 주면 따로 노드가 생겨 소용없음) — 웹에서 접근성(semantics)이 켜져 있으면
  (하네스·E2E·화면 낭독기) Flutter 웹 엔진은 `enabled` 표시가 없는 글자 칸의 `<input>` 을 `disabled` 로 만들어 포커스가 들어가지
  않는다(`TextField` 는 이 표시를 스스로 붙임). 이것은 봇이 처음에 찾아낸 문제다.
- `apps/student_web` 에는 다시 쓸 만한 IME 안전 입력 위젯이 없다(로그인 화면 `TextField` + composing 확인뿐) → 게임 안에서 처리.
- 자리표시 글자는 늘 같은 자리(빈 글자)로 둔다 — 없앴다 넣으면 Stack 자식 순서가 바뀌어 `EditableText` State 가 새로 만들어지고
  글자판 연결이 끊긴다(위젯 테스트로 찾아 고침).
- 조합 여부 = `TextEditingValue.composing`(범위가 있으면 조합 중) **또는** 브라우저 `compositionstart`~`compositionend`.
  봇이 찾아낸 것: Flutter 웹 엔진은 접근성(semantics)이 켜져 있으면(하네스·E2E·화면 낭독기 사용자) 글자 칸을
  `SemanticsTextEditingStrategy` 로 처리하는데, 이것은 composition 이벤트를 듣지 않아 **조합 범위를 프레임워크에 전혀 알려 주지 않는다**
  (접근성이 꺼진 보통 휴대폰의 `DefaultTextEditingStrategy` 는 알려 줌). 그대로 두면 조합 중인 글자로 자동 판정하고 입력칸을 지워
  IME 가 글자를 되살릴 수 있다. 그래서 `lib/src/web_bridge_web.dart` 가 문서에서 composition 이벤트를 직접 듣고(캡처 단계,
  composition 이벤트는 shadow DOM 밖까지 전달됨) 두 정보를 합쳐 쓴다. compositionend 가 오면 legacy 처럼 기다리던 판정을 한다.
- **브라우저 포커스와 FocusNode 맞추기**: 접근성이 켜져 있으면 숫자판·[확인] 같은 버튼을 누를 때 `<input>` 의 DOM 포커스는 빠지는데
  Flutter `FocusNode` 는 포커스로 남아, 그 뒤 입력칸을 눌러도 `requestFocus` 가 아무 일도 하지 않는다(타자 마법 봇이 찾음).
  `web_bridge_web.dart` 의 `focusout` 알림으로 DOM 포커스가 정말 빠졌으면 `FocusNode` 도 푼다 → 다시 누르면 글자판이 열린다.
  (암호 해독은 판정 뒤 글자판을 닫는 게임이라 다시 포커스하지는 않는다.)
- HtmlElementView 진짜 `<input>` 으로 바꿀 필요는 없었다: 아래 CDP 시험에서 글자 빠짐·중복이 나오지 않았다.

### 확인한 것 (Chromium, CDP)
`Input.imeSetComposition` 으로 자모 조합 과정(예: 눈 → ㄴ · 누 · 눈)을 그대로 보내고 `Input.insertText` 로 확정.
하네스 release 빌드(접근성 켜짐 = 엔진이 조합 범위를 알려 주지 않는 쪽) + 터치 에뮬레이션 320·430px 에서 봇이 낱말마다 확인: 입력칸 글자 = 친 글자(빠짐·중복 없음), 판정은 정확히 한 번,
판정 뒤 입력칸이 비고 0.5초 뒤에도 IME 가 글자를 되살리지 않음. 위젯 테스트(`flutter test`)는 `testTextInput` 으로 같은 흐름
(조합 중 값 → [확인]/완료 키 → 확정)을 확인.

### 확인하지 못한 것 — **미검증**
실제 Android Chrome(Gboard·삼성 키보드) / Samsung Internet / iPhone Safari 의 한글 글자판. 접근성이 꺼진 상태(보통 휴대폰)의 엔진 경로는 위젯 테스트(`testTextInput`)로만
확인했고 브라우저에서는 하네스가 접근성을 늘 켜기 때문에 봇으로 확인하지 못했다. CDP 의 조합 이벤트는 실제 IME 와
순서·타이밍이 다를 수 있다(특히 [확인]을 누를 때 조합이 끝나는 순서, 판정 뒤 지운 글자가 되살아나는지).

### 이 게임의 조합 처리
legacy: 조합 중 [확인]·Enter → `pendingJudge`, 입력칸 blur → compositionend 때 판정, 400ms 안에 안 오면 그때 값으로 판정.
Flutter: 조합 중 [확인] → `pendingJudge` + 포커스 빼기(unfocus) + 400ms 대비 타이머(legacy 와 같음). 그다음
- 접근성 꺼짐(보통 휴대폰): Flutter 가 포커스를 뺄 때 조합 범위를 확정하므로 그 순간 조합 중이던 마지막 글자까지 들어간 값으로 한 번 판정.
- 접근성 켜짐: 브라우저 blur → `compositionend` → (문서에서 들은) 알림으로 판정 — legacy 와 같은 순서.
어느 쪽이든 판정은 한 번(400ms 타이머가 다시 판정하지 않음을 봇이 확인).

## legacy 와 다른 점
- `norm()` 의 NFC 는 한글 첫가끝(U+1100 조합형 자모) → 완성형 조합만 직접 구현(Dart 에 NFC 가 없음). 답은 모두 한글·숫자라 결과는 같다.
- 문제 카드가 넘칠 때 legacy 는 글자 크기를 2단계(cb-compact / cb-tight)로 줄였고, Flutter 는 화면 높이(600 / 500px 미만)로 같은 2단계를 고르고
  그래도 넘치면 카드 내용을 통째로 줄인다(FittedBox).
- 이모지(🔐🔓🔒, 그림 암호 🎄⭐🔔🎁⛄🧦🍪🦌, 문제 은행 보기 🍎🚗🐟 등)는 Twemoji PNG 15개(96px).
- 규칙·점수·결과는 다른 점 없음.

## 하네스 봇 (E2E, Chromium 터치 에뮬레이션)
`tool/game_harness` release 빌드(`flutter build web --release --no-web-resources-cdn`)를 `e2e/bot_runner.mjs --module code_breaker` 로 실행
(봇: `packages/games/code_breaker/e2e/bot.mjs`). 사람처럼 화면 좌표를 손가락으로 누르고(Playwright touchscreen / CDP touch), 게임마다
중간에 백그라운드 일시정지(visibilitychange) 시험, 결과 화면·result_schema 키·manifest 검증 규칙(독립 JS)·하네스 가짜 서버 검증·제출 1번·가로 스크롤 없음을 확인.
에뮬레이션이며 실기기 시험이 아니다.

| 실행 | 화면 | 결과 | 활동 시간 |
|---|---|---|---|
| w320-lv3 | 320×568 | score 450, correct 3, answered 5 | 31.0초 |
| w430-lv1-assist | 430×932 | score 600, correct 4, answered 4 | 24.3초 |
| w320-lv6-challenge | 320×568 | score 1050, correct 7, answered 7 | 39.4초 |
| w430-lv5 | 430×932 | score 900, correct 6, answered 6 | 45.8초 |

실패 0건.

IME 확인(글자 문제): 입력칸 포커스(입력 요소) · 자모 조합 "눈사람"/"크리스마스" 등 빠짐·중복 없음 · 마지막 글자 조합 중 [확인] → 한 번 판정 · 완료 키 → 한 번 판정 · 400ms 대비 타이머가 두 번 판정하지 않음. 숫자판 입력, lv1·lv2 글자판 안 뜸, lv1 계산 합 10 이하, 누르는 곳 최소 크기(48 / 보조·lv1 64px)도 확인.

## deferred 조각 크기 (release, gzip -9)
이 게임을 열 때 받는 deferred 조각 합계 **62.0 KB** (이 게임만 쓰는 조각 17.2 KB + 다른 게임과 같이 쓰는 조각 44.8 KB) — 한도 300 KB 이하.
그림 assets 46.7 KB (PNG, 이미 압축됨; 처음 쓸 때 받음). main.dart.js 는 gzip 555.6 KB (모든 게임 공통, 이 게임 몫 아님).
