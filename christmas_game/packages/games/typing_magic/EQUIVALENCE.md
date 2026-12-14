# typing_magic (크리스마스 타자 마법, 글자 블록 모드 포함) — legacy 동등성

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
| 규칙 사본 | `lib/src/tm_sim.dart` (`TypingSim`) — 설정(`+x \|\| d`·`Math.round` 그대로), 낱말 고르기(블록 모드 8글자 이하·그림 낱말 걸러내기, 섞은 묶음 이어 붙이기), 키보드 판정(레벤슈타인 정확도·속도계수·정확히 같으면 자동 판정), 글자 블록(헷갈리는 글자 VOW_SIM/JONG_SIM + 다른 낱말 글자로 2개 더하기·섞기·3번 틀리면 다음 글자 반짝임·정확도 max(0.4, 1−0.2×실수)·다음 낱말 0.7초), 키보드 → 블록 바꾸기(지금 낱말 시간 이어짐), 반짝이(lowFx·글자판이 가릴 때 없음 — 난수 2개씩), 점수 0~1000, 결과 4키 |
| 낱말 | `words.json` 을 `lib/src/words_data.dart` 에 그대로 넣었다(게임 조각 안). 같은지 테스트가 확인 |
| 화면 | `lib/typing_magic.dart` — 위젯: 낱말 카드(그림·낱말·블록 칸) / 입력칸 + [확인] / 안내 / [🧩 글자 블록으로 하기] / 글자 블록 격자 / 장식·반짝이 / [✨ 마법 시작!] 시작 화면 |
| 시나리오 | 72개 = 18 × 4가지 플레이: 빠르고 정확 / 틀림 + **조합 중 [확인]** + **조합 중 Enter → compositionend → setTimeout(0) 판정** + 조합 끝 autoCheck + 일시정지 + 낱말 중간 블록으로 바꾸기 / 많이 틀림 + 빈 칸 확인 + 시작 전 블록으로 바꾸기 + 블록 실수 4번(도움 반짝임) / 아주 느림(시간 초과) |
| legacy 입력 | 글자 input 이벤트 2,619 · 판정 요청 78 · 블록 743 · 마법 시작 53 · 블록으로 바꾸기 14 · 일시정지 16. 시간 초과 10개 |
| 비교 | **고른 낱말 목록**, **글자 블록**(낱말마다 섞인 순서·헷갈리는 글자 포함 전체), 결과 JSON(score·correct·answered·accuracy), 끝난 프레임, 설정값, 검증 규칙 |
| 결과 | **72/72 같음** |
| 그 밖의 테스트 | 문자열 비교(NFC·공백·레벤슈타인·정확도), 점수 공식, 블록 도움·정확도 하한, 그림 이모지 빠짐 없음, 화면 끝까지 lv1(블록)·lv2(키보드 IME)·lv2 보조(첫 낱말 뒤 블록으로)·lv5 도전·lv6 — 조합 중에는 자동 판정 안 함, 조합 끝 자동 판정, 조합 중 [확인] 즉시 판정, 조합 중 완료 키는 조합이 끝난 뒤 판정, 판정 뒤 입력칸 비움, 64/48px |

## 한글 입력(IME) — 구현과 확인

- **입력칸**: Flutter `EditableText` (휴대폰 글자판). Material `TextField` 는 하네스(WidgetsApp, Material 없음)에서 쓸 수 없어
  `EditableText` 를 직접 쓰고, `Semantics(enabled: true, textField: true)` 로 감쌌다 — 웹에서 접근성(semantics)이 켜져 있으면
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

### 이 게임의 조합 처리 (legacy 와 같은 원칙)
- 조합 중에는 자동 판정(autoCheck) 안 함. 조합이 끝난 값(또는 조합 아닌 입력)이 낱말과 똑같으면 바로 판정.
- [확인] 버튼 → **곧바로** 판정, 값에는 조합 중 글자도 들어 있다 (legacy `onOkClick` 이 그렇다).
  게임 영역을 눌러도 글자판을 닫지 않는다(`onTapOutside` 무시 — legacy 는 pointerdown preventDefault).
- 완료 키(Enter) → 조합 중이면 `pendingSubmit` → 조합이 끝나면 판정(legacy `setTimeout(submitWord, 0)` 처럼 `Timer.run`).
  `onEditingComplete` 를 비워 두어 Flutter 가 완료 키에서 조합을 지우고 글자판을 닫는 기본 동작을 막았다(legacy 도 글자판 유지).
  legacy 에 없는 400ms 대비 타이머를 하나 더했다(조합 끝 알림이 오지 않는 글자판 대비).
- 판정 뒤 조합 중이었으면 포커스를 뺐다가(연결 끊기) 지우고 다시 포커스 — legacy `clearInput()` 과 같은 이유(일부 안드로이드
  글자판이 지운 글자를 되살림).

## legacy 와 다른 점
- 세로 배치: legacy 는 넘치는 부분이 잘렸다(작은 화면 + 큰 블록 + 그림이면 마지막 블록 줄이 잘릴 수 있음). Flutter 는 블록·버튼 크기는
  그대로 두고 낱말 카드를 줄이며(FittedBox), 장식(🎄·반짝이)은 남는 자리만 쓴다.
- 'kb'(글자판이 화면을 가림) 판단: legacy `visualViewport` 높이 대신 `MediaQuery.viewInsets.bottom` + 포커스. 높이 360px 미만 규칙은 같음.
  글자판이 입력칸을 가리지 않게 `scrollIntoView` 하던 부분은 없음(입력칸이 화면 위쪽에 있음) — 실기기 **미검증**.
- `norm()` NFC 는 한글 첫가끝 → 완성형만 직접 구현.
- 이모지(낱말 그림 30개·🪄✨⚡✍️🎄🧩👆⭐❄️🎁)는 Twemoji PNG 34개(128px).
- 규칙·점수·결과는 다른 점 없음.
