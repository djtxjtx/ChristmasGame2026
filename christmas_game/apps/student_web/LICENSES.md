# 학생 웹에 들어 있는 남의 저작물

앱 안에서는 지도·내 정보 화면의 **정보 · 라이선스** 링크(`/#/about`)에서 같은 내용을 보여 준다.

## 글꼴 — Pretendard

- 파일: `assets/fonts/CGKorean-Regular.otf`, `CGKorean-Bold.otf`, `CGLatin-Regular.otf`, `assets/fonts_ext/CGKoreanExt-*.otf`
  (Pretendard 에서 글자 일부만 잘라 낸 파생 글꼴. 가족 이름을 CGKorean/CGKoreanExt/CGLatin 으로 바꿨다 — 예약 글꼴 이름 "Pretendard" 를 쓰지 않음)
- Copyright (c) 2021, Kil Hyung-jin (https://github.com/orioncactus/pretendard), with Reserved Font Name Pretendard.
- 라이선스: **SIL Open Font License 1.1** — 전문: `assets/fonts/Pretendard-LICENSE.txt` (글꼴 파일 옆, `assets/fonts_ext/` 에도 같은 파일)

## 이모지 그림 — Twemoji

- 파일: `assets/emoji/emoji_atlas.webp` (+ `emoji_index.json`), `tool/emoji/build_emoji.py` 로 생성
- 그림: Twemoji, Copyright Twitter, Inc and other contributors (현재 jdecked/twemoji 유지).
  **CC BY 4.0** (https://creativecommons.org/licenses/by/4.0/) — 크기를 줄이고 한 장으로 모은 것 외에 바꾸지 않음.
- SVG 를 받은 npm 묶음 `@twemoji/svg` 15.0.0 (Samuel Kopp) 은 MIT. 앱에는 SVG 를 넣지 않고 래스터 그림만 넣는다.

## Dart / Flutter 패키지

| 패키지 | 라이선스 |
|---|---|
| Flutter 엔진·프레임워크, `material_ui`, `flutter_web_plugins` | BSD-3-Clause (빌드의 `assets/NOTICES` 에 엔진이 쓰는 Skia·HarfBuzz·ICU 등 전체 고지 포함) |
| `go_router` 18.2.0 | BSD-3-Clause (The Flutter Authors) |
| `flutter_riverpod` / `riverpod` 3.5.0 | MIT (Remi Rousselet) |
| `qr` 4.0.1 | BSD-3-Clause (the Dart QR project authors) |
| `web` 1.1.x | BSD-3-Clause (the Dart project authors) |

`flutter build web` 이 만든 `build/web/assets/NOTICES` 에 위 패키지들의 라이선스 전문이 모두 들어 있다.
