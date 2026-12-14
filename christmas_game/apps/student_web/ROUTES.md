# 학생 웹 주소 대응표 (서버 이식 담당자용)

학생 웹(Flutter Web)은 **해시 주소**(`/#/map`)를 쓴다. 빌드는 `--base-href /` 로 서버 뿌리(`/`)에서 내려 준다.
서버(v4 Dart 서버, 지금은 `tool/dev_proxy.py` 가 같은 일을 흉내 냄)는 아래 표대로 응답하면 된다.

## 1. 앱이 그리는 화면 (해시 라우트)

| 해시 주소 | 화면 | legacy 파일 | 비고 |
|---|---|---|---|
| `/#/` | 시작 | `/` | `/api/me/status` 가 되면 `/#/map`, 아니면 `/#/login` |
| `/#/join?next=` | 회원가입 | `join.html` | `allow_signup=false` 면 안내 화면(`/#/msg`)으로 |
| `/#/login?next=` | 로그인 | `login.html` | `next` 는 legacy 와 같은 정규식으로 검사(`/` 로 시작, 외부 주소 금지). `/t/…` 면 서버로 전체 이동 |
| `/#/map?welcome=1` `?joined=1` | 미션 지도 | `map.html` | 가입 직후 `welcome=1`(NFC 안내 1회), 이미 로그인 상태로 가입 태그 `joined=1` |
| `/#/play/<게임ID>?preview=1&difficulty=` | 미션 소개 + GameHost 자리 | `play.html` | `lib/src/play/play_host.dart` 한 파일이 연결 지점 |
| `/#/shop` | 선물 상점 + 내 선물(수령 번호·QR) | `shop.html` | |
| `/#/ranking` | 랭킹(학년대 탭) | `ranking.html` | |
| `/#/board` | 교실 대형 화면 랭킹 | `ranking.html` (board=1) | 해시 밖 `/board` 로 열어도 됨(아래 3) |
| `/#/awards` | 시상 화면 | `awards.html` | 해시 밖 `/board?mode=awards` |
| `/#/me` | 내 정보 · 도움말 언어 | `me.html` | |
| `/#/msg?title=&body=&link=&link_text=` | 안내 화면 | `message.html` | 서버의 `message_page()` 대신. 글은 모두 일반 텍스트로 표시 |
| `/#/treasure?state=&emoji=&title=&sub=&note=&progress=` | 숨은 보물 결과 | `treasure.html` | 서버가 만든 글을 그대로 전달. `state=new` 면 색종이 |
| `/#/net-test` | Wi-Fi 연결 테스트 | `nettest.html` | 해시 밖 `/net-test` 로 열어도 됨 |
| `/#/setup?scan=<코드>` | NFC 태그 등록 도우미 | `setup.html` | 모든 `/api/setup/*` 요청에 `X-CG: 1` |
| `/#/about` | 정보 · 라이선스 | (새 화면) | Pretendard OFL, Twemoji CC BY 4.0 |

## 2. 서버가 처리하는 주소 → 응답 규칙

legacy 서버는 이 주소들에서 **HTML 화면**이나 **옛 화면 주소로 302** 를 돌려준다. v4 서버는 이렇게 바꾼다.

| 요청 | legacy 응답 | v4 서버(및 dev_proxy) 응답 |
|---|---|---|
| `GET /t/<코드>` | 302 `/play/<id>`, `/map?joined=1`, `/join`, `/login?next=/t/CODE[?k=]`, `/shop`, `/treasure/<코드>?new=1`, `/setup?scan=CODE`, `/teacher?…`, 또는 `message.html` | 302 위치가 **옛 화면 주소**면 `/#` 를 앞에 붙임(`/#/play/<id>` …). `/treasure/…`, `/teacher…` 처럼 서버 주소면 그대로. HTML 안내 화면이면 302 `/#/msg?title=…&body=…&link=…&link_text=…` |
| `GET /l/<토큰>` (로그인 카드 QR) | 쿠키 심고 302 `/map` 또는 `message.html` | 같은 규칙 (쿠키 `Set-Cookie` 는 그대로 전달) |
| `GET /setup/<토큰>` (등록 도우미 QR) | 쿠키 심고 302 `/setup`, 또는 `message.html` | 302 `/#/setup` / `/#/msg?…` (쿠키 그대로) |
| `GET /treasure/<코드>[?new=1]` | `treasure.html` (서버가 글 채움) | 302 `/#/treasure?state=&emoji=&title=&sub=&note=&progress=` (값은 서버가 만든 일반 텍스트, URL 인코딩) |
| `GET /join`, `/login`, `/map`, `/shop`, `/ranking`, `/me`, `/setup`, `/play/<id>` (브라우저가 직접 연 옛 주소) | 각 HTML | 302 `/#<같은 경로와 쿼리>` |
| `GET /board`, `/board?mode=awards`, `/net-test` | 각 HTML | **index.html 을 그대로** (주소 유지). 앱이 `location.pathname` 을 읽어 `/#/board`, `/#/awards`, `/#/net-test` 를 고른다 |
| `GET /` | 302 `/map` 또는 `/login` | index.html (앱이 `/api/me/status` 로 판단) |
| `/api/*`, `/games/*`, `/media/*`, `/static/*`, `/admin*`, `/teacher*`, `/favicon.ico` | — | 그대로 (학생 웹과 무관) |

- 쿠키는 한 출처(같은 호스트·포트)에서 오가므로 아무것도 고치지 않는다.
- 안내 화면의 `link` 는 `/` 로 시작하는 주소만 쓴다. 앱은 `link` 가 옛 화면 주소면 해시 화면으로, `/t/…` 같은 서버 주소면 전체 페이지 이동으로 연다(`lib/src/nav.dart` `goPath`).
- 302 대신 HTML 안내를 직접 주고 싶다면 index.html 을 주고 해시를 `/#/msg?…` 로 붙여도 같다.

## 3. 해시 밖에서도 동작해야 하는 주소

| 주소 | 동작 |
|---|---|
| `/t/<코드>` | 위 2의 규칙 (NFC 태그에는 이 주소만 기록) |
| `/board`, `/board?mode=awards` | index.html → 앱이 `/board#/board`, `/board?mode=awards#/awards` 로 표시 |
| `/net-test` | index.html → `/net-test#/net-test` |

구현: `lib/src/router.dart` `initialLocation()` — 해시가 있으면 해시, 없으면 `pathname` 을 앱 경로로 바꾼다.

## 4. API (legacy 와 같은 JSON)

학생 웹이 부르는 API: `/api/config`, `/api/signup`, `/api/login`, `/api/logout`, `/api/me/status`, `/api/me/help_lang` (GET/POST),
`/api/map`, `/api/treasures/summary`, `/api/play/<id>/info`, `/api/shop`, `/api/shop/order`, `/api/shop/cancel`, `/api/shop/mygifts`,
`/api/ranking/bands` (`?board=1`), `/api/board/awards`, `/api/admin/awards/next` (POST, `X-CG: 1`), `/api/promo?slots=`,
`/api/help?lang=`, `/api/help_request` (409 = 이미 요청함), `/api/notifications/seen`, `/api/ping`,
`/api/setup/state|expect|confirm_scan|cancel_scan|save|end` (`X-CG: 1`).
서버가 붙이는 `xnotice`(학생: `{announce, help}`, 대형 화면: `{board:[…]}`)는 `lib/src/api.dart` 가 모든 응답에서 꺼내 공지 띠로 보낸다.

QR(수령 번호)은 앱이 직접 그린다(`qr` 패키지 + CustomPainter, 내용 = 5자리 수령 번호, legacy `/api/shop/pickup_qr/<id>.png` 와 같은 내용).
