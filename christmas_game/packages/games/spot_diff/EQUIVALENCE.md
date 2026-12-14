# spot_diff (다른 그림 찾기) — 레거시 HTML 버전과의 동등성 확인

레거시 `legacy_python/games/spot_diff/game.js` (원본, 수정하지 않음)를 Node 에서 그대로 실행해 기록을 만들고,
같은 입력·같은 난수·같은 프레임 간격을 Flutter 버전의 게임 규칙 코드(`lib/src/logic.dart` 의 `SpotLogic` + 웹에서도 같은 값을 내는 `Mulberry32` (16비트 나눠 곱하기). 장면 시드는 레거시처럼 첫 `Math.random()` 한 번으로 만든다)에 다시 넣어 **결과가 비트 단위로 같은지** 비교한다.

## 방법
1. **레거시 실행기** `tool/legacy_equiv/shim.mjs`
   - 원본 `game.js` 를 `vm` 컨텍스트에서 실행한다. 가짜 DOM(요소·classList·이벤트·크기)·가짜 canvas, 실제 `framework.js` 와 같은 모양의 `ctx` (`elapsed` = 프레임 dt 의 합, `loop`, `after`, `hud`, `finish` 등)를 준다.
   - `Math.random` 은 **부른 함수 이름**으로 나눈다: 규칙 함수(`onHint`, 그리고 게임 생성 함수 본문) → `mulberry32(seed)`, 그 밖(눈송이·불꽃 같은 꾸밈) → 별도 난수. 그래서 꾸밈 효과가 규칙 난수 순서를 바꾸지 않는다(Flutter 쪽도 꾸밈 난수를 따로 쓴다).
   - `Date.now` 고정, 프레임 간격은 `dtSeq(dtSeed)` (대부분 1/60초 ± 4ms, 3% 확률로 30~50ms 끊김).
   - 프레임마다: `elapsed += dt` → 봇이 입력(포인터 down/move/up, 버튼) 생성 → loop 콜백. 봇은 `?debug=1` 로 노출되는 레거시 디버그 상태를 읽는다.
   - 기록: 입력 이벤트(프레임 번호 포함), 30프레임마다 상태 스냅숏, 끝난 프레임, 경과 시간, 결과 JSON, 추가 정보.
2. **서버 규칙** `tool/legacy_equiv/pyserver.py` — 레거시 `app/games_registry.effective_settings` + `app/levels.apply_mode` 로 단계·모드별 설정을 만들고, 레거시 `validate_result` 로 결과를 검증한다(활동 시간 = 경과 + 준비 3초).
3. **기록 만들기** `node test/equivalence/gen_fixtures.mjs` → `test/fixtures/legacy_runs.json`
   - lv1~lv6 × normal/assist/challenge × 시드 1, 2, 3 = **54판**, 화면 크기 320×470 / 360×600 / 430×780 / 390×650 을 돌려 쓰고, 3판에 1판은 lowFx.
   - 봇: 시드 1 = 보통 봇(가끔 힌트·틀림), 시드 2 = 빠르고 힌트·틀림이 많은 봇, 시드 3 = 아주 느린 봇(대부분 틀림 → 시간 초과).
4. **Dart 재생** `test/equivalence_test.dart`
   - 같은 `mulberry32(seed)`·같은 `dtSeq`·같은 입력을 같은 프레임에 넣는다. JS 숫자 의미(`||`, `|0`, `Math.round`, `Math.hypot` 등)는 `lib/src/js.dart` 로 맞췄다.
   - 비교(정확히 같음): **장면 생성 결과(시드·물체 목록·다른 곳 목록·그림 2장 배치·다른 곳 복사본)**, 매 30프레임 상태(점수, 다른 곳별 찾음 여부, 힌트 준비·반짝임·대상·사용 수), 끝난 프레임, 경과 시간, 결과 JSON.
   - 추가로: 판마다 Dart `applyMode(effectiveSettings(...))` == 레거시 Python 설정 (lv1~lv6 × 3모드 전부 등장), Dart `validateResult` 의 통과 여부 == 레거시 Python 판정, 그리고 모든 판이 서버 검증 통과.

## 결과 (2026-12-14)
- 54/54판 비트 단위 일치, 모든 판 레거시 서버 검증 통과(ok), Dart 검증 통과 여부 일치.
- lv1~lv6 × normal/assist/challenge 18조합 모두 설정 일치.
- 다시 확인: `node test/equivalence/gen_fixtures.mjs && flutter test`

## 범위 밖 (같다고 주장하지 않음)
- 그리기(색·애니메이션·꾸밈 효과)는 눈으로 비교했을 뿐 픽셀 비교는 하지 않았다. 이모지는 기기 글꼴 대신 동봉한 Twemoji PNG(CC BY 4.0, `assets/emoji/LICENSE.txt`)로 그린다.
- 소리·진동은 Flutter 쪽에서 공통 `Sfx` 로 추가했다(규칙·점수에 영향 없음).
- 실제 스마트폰 확인은 **미검증** (Chromium 터치 에뮬레이션만 함).
