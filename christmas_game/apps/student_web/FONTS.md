# 글꼴·이모지 처리 (학생 웹)

목표: **외부 요청 0**(학원 Wi-Fi, 인터넷 없음), 첫 접속을 가볍게, 어떤 글자가 와도 화면이 깨지지 않게.

## 1. 글꼴 묶음

| 가족 이름 | 파일 | 담긴 글자 | 언제 받나 | 크기(원본 / gzip) |
|---|---|---|---|---|
| `CGKorean` (Regular, Bold 700) | `assets/fonts/CGKorean-*.otf` | ASCII + KS X 1001 완성형 한글 2,350자 + KS X 1001 기호·호환 자모 + 자주 쓰는 기호 (실제 3,146자) | 첫 화면과 함께 (pubspec `fonts:`) | Regular 435,360 / 284,955 B, Bold 430,260 / 286,127 B |
| `CGKoreanExt` (Regular, Bold) | `assets/fonts_ext/CGKoreanExt-*.otf` | 나머지 현대 한글 음절 8,822자 (가~힣 11,172자 중 기본에 없는 글자) | **필요할 때만** `FontLoader` 로 (pubspec `assets:` 에만 있고 `fonts:` 에는 없음) | Regular 958,252 / 679,979 B, Bold 960,620 / 697,977 B |
| `Roboto` (별칭) | `assets/fonts/CGLatin-Regular.otf` | ASCII 만 (Pretendard 에서 추출) | 첫 화면과 함께 | 17,140 / 9,561 B |

- 원본: Pretendard (SIL Open Font License 1.1). 라이선스 전문은 `assets/fonts/Pretendard-LICENSE.txt`, `assets/fonts_ext/Pretendard-LICENSE.txt`.
- 만드는 법: `python tool/fonts/build_student_fonts.py <Pretendard otf 폴더> [LICENSE.txt]`
  → `tool/fonts/make_font_subset.py` 로 두 묶음을 자르고, CGLatin 을 만들고, **실제 cmap** 에서 글자 범위를 읽어
  `lib/src/text/font_coverage.g.dart` (kBasicRanges / kExtRanges) 를 만든다. 범위 목록에 있지만 Pretendard 에 없는 글자 294개(⅔ ∀ ⑴ ⓐ ✕ 등)는 자동으로 빠진다.
- **`Roboto` 별칭이 필요한 이유**: Flutter 엔진은 `Roboto` 가족이 등록되어 있지 않으면 기본 글꼴로 쓰려고 `fonts.gstatic.com` 에서 받아 온다. 작은 ASCII 글꼴을 `Roboto` 이름으로 등록해 이 요청을 없앴다.
- **`fontFallbackBaseUrl`**: `web/flutter_bootstrap.js` 에서 `assets/fonts-fallback/` (같은 서버, 비어 있음)으로 지정. 엔진이 어떤 글자를 못 찾아 Noto 글꼴을 찾더라도 외부로 나가지 않고 같은 서버에서 404 를 받는다. 엔진은 404 를 "영구 실패"로 기록하고, 실패가 쌓이면 그 세션에서 대체 기능을 끈다.
- `flutter build web --no-web-resources-cdn` → CanvasKit/skwasm 도 빌드 폴더에서 받는다.

## 2. 화면 글자 그리기 규칙 (`lib/src/text/`)

모든 화면 글은 `CGText`(→ `segment()`) 를 거친다.

1. **이모지** → Twemoji 그림 묶음(아래 3)에서 잘라 그린다(`WidgetSpan`). 가장 긴 것부터 맞춘다(ZWJ·피부색·국기 조합 포함).
   글꼴에 있는 한 글자 기호(★ ♥ → 등)는 FE0F 가 붙지 않으면 글자로 둔다.
2. **기본 글꼴에 있는 글자** → 그대로.
3. **확장 한글 음절**(예: 똠·햏·뷁) → `CGKoreanExt` 로딩을 시작하고, 오기 전에는 그 자리를 전각 공백(U+3000, 기본 글꼴에 있음)으로 둔다. 오면 다시 그린다.
   이렇게 해서 엔진의 Noto 대체가 아예 일어나지 않는다. 한 번 받으면 브라우저 캐시를 쓴다.
4. **아무 글꼴에도 없는 글자**(한자·러시아어·⅔ 등):
   - 관리자·학생이 입력한 글(공지, 이름, 상품 이름, 안내 문구 등 `domFallback: true`) → **DOM `textContent`** (`DomText`, `HtmlElementView` 안의 `<div>`). 기기 시스템 글꼴로 그려지므로 글자가 그대로 보이고, HTML 로 해석되지 않는다(innerHTML 미사용).
   - 그 밖(앱이 쓴 고정 글) → `□` 자리표시로 바꿔 줄 높이·폭이 흔들리지 않게 한다. 앱 고정 글은 빌드 때 모두 글꼴/이모지 범위 안에 있음을 확인했다.
5. **러시아어·중국어 도움말**(도움말 창, 그림 카드 번역 줄, 도와주세요 시트 번역)은 언제나 `DomText` (`lang="ru"` / `lang="zh-CN"`) — 엔진 글꼴 대체를 쓰지 않는다.
6. 언어 선택 버튼의 `Русский` `中文` 처럼 앱 고정 글 중 기본 글꼴에 없는 것도 같은 DOM 경로로 그린다.

### 입력칸(TextField)

- 이름 입력칸에 확장 음절을 치면 `FontService.ensureFor` 가 확장 글꼴을 미리 받는다. 받기 전 아주 짧은 순간에는 엔진이 대체 글꼴을 찾으며(같은 서버 404, 외부 요청 없음) 그 글자가 잠깐 비어 보일 수 있다.
- 이름은 한글 2~10자만 허용되므로 한자·키릴 문자가 입력칸에 들어올 일은 없다. 공지·관리자 글은 입력칸이 아니라 표시만 한다.

## 3. 이모지 그림 묶음

- `tool/emoji/build_emoji.py <twemoji svg 폴더>` 가 legacy 학생 화면·게임·시드 데이터·서버 코드·새 Dart 코드(`apps/student_web/lib`, `packages/games`)에서
  쓰인 이모지를 모두 찾아(현재 122개) + 관리자가 고를 만한 이모지 150개를 더해 **217개**를 96px 칸으로 그린 WebP 묶음 1장
  (`assets/emoji/emoji_atlas.webp`, 329,482 B) + 위치표(`emoji_index.json`, 3,472 B)로 만든다. 코드나 데이터에 새 이모지를 넣으면 다시 실행한다.
- 묶음에 없는 이모지 → 같은 크기의 회색 둥근 자리표시(글자 폭·줄 높이 유지).
- 출처: Twemoji 그림 © Twitter, Inc 및 기여자, **CC BY 4.0**. 앱의 `정보 · 라이선스` 화면(`/#/about`)과 `LICENSES.md` 에 표시.

## 4. 검증 (test_e2e)

- 첫 접속 요청에 `fonts_ext` 가 없음, 확장 음절이 든 공지가 오면 그때 `CGKoreanExt-*.otf` 를 받음 (`flow.js` `extFont`).
- 공지 `⅔` 같은 글자는 DOM `textContent` 로 그대로 보임 (`noticeDomText`).
- 러시아어 도움말은 `[data-cg-dom-text][lang=ru]` 요소로 표시 (`helpDomRu`).
- 외부 요청 0 (모든 검사에서 `external: []`).

## 5. 미검증

- 실제 Android·iPhone 에서 DOM 글자(시스템 글꼴)와 캔버스 글자의 줄 맞춤 — Chromium 에뮬레이션에서만 확인.
- iOS Safari 에서 `FontLoader` 지연 로딩 동작.
