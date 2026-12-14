# Python → Dart 서버 이식 규칙 (packages/server)

이 문서는 `legacy_python/app/*.py`(Flask 서버)를 이 패키지로 옮기는 다음 작업자(사람·AI)를 위한 약속이다.
저장소 최상위 `CLAUDE.md` 의 개발 규칙(협찬·게임 목록 하드코딩 금지, `games.id` 기준 기록, 학생 데이터 자동 삭제 금지,
스키마는 ADD COLUMN / CREATE IF NOT EXISTS 만, 사용자 입력은 일반 텍스트)이 여기에도 그대로 적용된다.
`legacy_python/` 은 기준(reference)이다. 테스트 모드용 파일을 `legacy_python/tests/` 에 **추가**하는 것 말고는 고치지 않는다.

## 1. 구조

```
packages/core/            cg_core — 순수 Dart (dart:io 금지). 단계·설정·결과 검증·별 계산·Python 호환 도우미(py.dart)
packages/server/
  bin/server.dart         실행 파일 (= app/main.py --headless). 1분마다 세션 정리·최종 순위 확정·10분 자동 백업·IP 갱신
  lib/src/<모듈>.dart     Python 모듈 1개 = Dart 파일 1개 (이름도 같게: app/play.py → play.dart)
  lib/src/web.dart        Flask 흉내(라우팅·세션 쿠키·jsonify·send_file·multipart). 모든 라우트는 App 에 등록
  lib/src/helpers.dart    server.py 의 공통 도우미(page, messagePage, currentStudent, isAdmin, studentRequired, adminRequired…)
  lib/src/server.dart     server.py 의 라우트 + createApp() + registerModules 목록
  lib/src/test_hooks.dart /__test/* (CG_TEST_HOOKS=1 일 때만)
  assets/seed, assets/static   프로그램 폴더(개발용). games/ 가 없으면 ../../games(= packages/games) 를 쓴다
  test/                   Dart 단위 테스트 (security_test.dart: PBKDF2·Fernet·Python 교차 확인)
packages/games/<모듈>/    manifest.json + assets (JS 없음). secret_room 은 manifest 만
```

실행: `dart run bin/server.dart --port 8080 --host 0.0.0.0 --data-dir <경로> --program-dir <경로>`
(sqlite3 3.x 가 build hook 을 쓰므로 실행 파일은 `dart compile exe` 가 아니라 `dart build cli -t bin/server.dart` 로 만든다.)

데이터 폴더: `--data-dir` → `CG_DATA_DIR` → 기본값(Windows `%LOCALAPPDATA%\ChristmasGame2026`,
macOS `~/Library/Application Support/ChristmasGame2026`, Linux `~/.christmasgame2026` = Python 판과 같음).
추가 게임은 `<데이터>/games_extra/` 도 읽는다.

## 2. 이식 규칙

1. **모듈 등록**: 라우트가 있는 모듈은 `void register(App app)` 을 만들고, `server.dart` 의 `registerModules` 목록에
   한 줄을 더한다(Python `server.register` 끝의 `xxx.register(app, helpers=...)` 와 같은 순서). helpers 딕셔너리 대신
   `helpers.dart` 의 함수를 직접 import 한다.
2. **같아야 하는 것**: 경로, HTTP 메서드, 상태 코드(400/401/403/404/409/429/503…), JSON 키 이름, 한국어 메시지 글자 하나까지.
   응답은 `jsonResponse` / `err(msg, status, extra)` / `ok({...})` 를 쓴다(Flask jsonify 와 같은 키 정렬·간결한 구분자).
3. **시계는 하나**: 업무 시각은 반드시 `clock.dart` 의 `now()` (Python `time.time()`). 테스트 훅이 이 시계만 앞당긴다.
   쿠키 만료·암호 토큰 시각처럼 "벽시계"가 필요한 곳만 `wallNow()`.
4. **DB**: `db.q / db.q1 / db.tx((c) {...})`. `tx` 는 `BEGIN IMMEDIATE`, 몸체는 동기 함수, 안에서 다시 tx 를 부르면 같은 트랜잭션에
   합류한다(Python 은 재진입 불가였지만 결과는 같다). 설정은 캐시하지 않는다(`db.getSetting` 은 매번 DB 를 읽는다).
   값은 Python 과 같은 JSON 으로 저장된다(`pyDumps`) — 두 서버가 같은 DB 파일을 번갈아 써도 된다.
   스키마 변경 전에는 `db.backupDb('before_...')`.
5. **Python 의미 흉내**: `truthy`(= `if x:`), `pyOr`(= `a or b`), `pyInt`/`pyFloat`(= `int()`/`float()`, 실패 시 예외),
   `pyRound`(banker's), `pyStr`, `pyDumps`, `htmlEscape`(= `html.escape`). 튜플을 돌려주던 함수는 Dart record `(a, b)` 를 쓴다.
6. **업무 로직에 테스트 분기 금지**: `Config.instance.testHooks` 는 `test_hooks.dart` 와 `web.dart`(가짜 접속 주소 헤더)에서만 읽는다.
7. 주석은 한국어 또는 영어. 사용자에게 보이는 글은 한국어(Python 과 동일).

## 3. 이식 현황 (2026-12 기준, test_api.py 37개 통과)

| Python 모듈 | Dart | 상태 |
|---|---|---|
| config, db, security, bootstrap, data_migrations | 같은 이름 | 전체 |
| server.py | server.dart, helpers.dart, web.dart | 전체 (학생 페이지·학생 API·태그 라우팅·정적 파일) |
| admin_api.py | admin_api.dart | 전체 라우트 |
| play, shop, promo, games_registry, levels, crowd(test_v35_crowd.py 통과), awards, duels, event_state, netinfo | 같은 이름 | 함수 전체 (라우트는 server/admin_api 에 있음) |
| main.py (headless) | bin/server.dart | 전체 (창(GUI)·자동 시작은 데스크톱 앱 단계에서) |
| roster.py | roster.dart, xlsx_io.dart, cp949.dart | 전체 (`/l/<token>` + 실패 제한, `/api/admin/roster/*` 양식·미리보기·검증·등록(한 트랜잭션)·결과 내려받기, 로그인 카드 재발급·인쇄, 포스터). xlsx 읽기/쓰기는 xlsx_io.dart(OOXML 직접), CP949 CSV 는 cp949.dart 표. test_v35_roster.py 통과 |
| rank_groups.py | rank_groups.dart | 전체 (`/api/ranking/bands` 보드 모드, `/api/admin/rank_groups*`, 통계, export.csv/xlsx — xlsx 는 xlsx.dart `xlsxBytes`). test_v34_ranking.py 통과 |
| help_i18n.py | help_i18n.dart | 전체 (`/me`, `/api/help`, `/api/me/help_lang`, `/api/admin/help_texts`). test_v34_help.py 통과 |
| pickup.py | pickup.dart | 전체 (`/api/admin/order_batch/*` 일괄 승인(1건씩 shop.approve)·거절, `/api/admin/pickup/*`, 미수령 인쇄, `/admin/pickup`, `/api/shop/mygifts`, 수령 QR). test_v36_orders.py 통과 |
| event_state.py | event_state.dart | 전체. 행사 종료/재개 라우트는 admin_api.dart 의 `/api/admin/event` (test_v36_event.py Dart 모드 통과) |
| final_results.py | final_results.dart, xlsx.dart | 전체 (시상 순차 공개 `/api/board/awards`·`/api/admin/awards/*`, 시상 명단·인증서 인쇄, Excel 6개 시트 = xlsx.dart 의 OOXML 직접 쓰기, 결과 백업 zip = `VACUUM INTO` 복사본). test_v36_final.py 통과 |
| announce.py, helpreq.py | 같은 이름 | 전체 (등록은 notice_feed.register 가 함께 한다 — Python 과 같음) |
| notice_feed.py | notice_feed.dart | 전체. `app.afterRequest` 훅(=shelf 응답 후처리)으로 같은 규칙(200·JSON·/api/·preview 제외)에 xnotice 를 덧붙임. 키는 jsonify 처럼 정렬 |
| treasure.py | treasure.dart | 전체 (`/treasure/<code>`, `/api/treasures/summary`, `/api/admin/treasures*`) |
| tag_setup.py | tag_setup.dart | 전체 (`/setup/<token>` 도우미 쿠키, `/api/setup/*`, `/api/admin/tag_setup/*`, `/admin/print/tag_order`, `/api/admin/tags/order.csv`, rewrite_warning) |
| supervisor.py | supervisor.dart | 전체. `ServerSupervisor`(500ms 감시, 죽은 HTTP 서버를 같은 포트로 다시 띄움 — bin/server.dart 가 사용), AutoBackup(10분·24개), IP 변경 경고, status_snapshot. Windows 전용(절전 방지 = FFI SetThreadExecutionState, 배터리 = powershell)은 다른 OS 에서 False/None, 자동 시작은 Python 처럼 .cmd 파일. test_v35_server_protect.py 통과(Windows 부분은 미검증) |
| qrcode (라이브러리) | qr_image.dart | qr 4.0.1 + image 로 PNG(ECC M, box/border 는 Python 과 같은 의미) |

남은 라우트를 옮길 때는 같은 이름의 Python 테스트(`tests/test_v34_*.py` … `test_v38_tag_setup.py`)를 Dart 모드로 돌려 확인한다(4절).

## 4. 테스트

```bash
# Dart 단위 테스트
cd christmas_game/packages/core   && dart test
cd christmas_game/packages/server && dart test        # python3 + cryptography 가 있으면 교차 확인까지

# 같은 pytest 를 Dart 서버에 (실제 HTTP)
cd legacy_python && CG_TARGET=dart python -m pytest -q tests/test_api.py
# Python 서버(일반 모드) — 바뀌지 않아야 한다
cd legacy_python && python -m pytest -q tests/
```

Dart 모드 동작(`legacy_python/tests/conftest.py` 끝 + `tests/dart_shim/`):
- 세션에서 한 번 `dart build cli` (소스가 바뀐 경우만, 결과는 `packages/server/.dart_tool/cg_test_server/`). Dart 경로는 `CG_DART` 로 바꿀 수 있다.
- 테스트마다 임시 데이터 폴더 + 빈 포트 + `CG_TEST_HOOKS=1` 로 서버를 띄운다. 로그는 `<tmp>/dart_server.log`.
- `app.test_client()` 는 Flask 테스트 클라이언트와 같은 모양(get/post/put/delete, json=, data=, content_type=, headers=,
  query_string=, follow_redirects=, `.environ_base` 의 REMOTE_ADDR·HTTP_X_CG)이고 응답은 status_code, get_json(), data,
  get_data(as_text=), headers, mimetype, content_type, location 을 가진다.
- `clock.advance(초)` → `POST /__test/clock`.
- `from app import ...` 는 `dart_shim/app` 대역: config·db·security 는 legacy Python 코드를 그대로 실행(같은 DB·pin.key 를 직접 씀),
  games_registry·levels·data_migrations·promo 는 `POST /__test/rpc` 로 Dart 함수를 부른다(`_rpc_module.py`, 튜플은 `{"__tuple__": [...]}`).
  새 테스트가 다른 모듈 함수를 쓰면: ① `test_hooks.dart` 의 `rpcFunctions`/`rpcConstants` 에 Python 이름으로 추가
  ② `dart_shim/app/<모듈>.py` 를 같은 3줄 모양으로 추가.
- 테스트가 `monkeypatch.setattr(event_state, "_clock", clock)` 처럼 모듈 시계를 바꿔 끼우면, 대역 모듈에 그 이름(`_clock`, `_now`)을
  빈 값으로 두기만 한다(event_state·announce·helpreq·tag_setup). Dart 서버의 시계는 하나이고 `clock.advance()` 가 이미 `/__test/clock` 으로
  그 시계를 앞당기기 때문이다. Python 연결 객체를 받는 함수(`shop.available_coins(conn, sid)`)는 대역에서 conn 을 빼고 부른다.
  v3.6~v3.8 RPC 함수 목록은 `test_hooks_v36.dart`.
  v3.4~v3.6(roster·help_i18n·crowd·play·pickup·supervisor·netinfo·`app.url_map`) 은 `test_hooks_v35.dart`. 이 묶음의 대역 특이점:
  - `monkeypatch.setattr(roster.security, "enc_pin", fn)`: 대역이 fn 을 테스트 프로세스의 작은 HTTP 콜백 서버에 등록하고
    Dart `roster.encPinImpl` 이 그것을 부른다. fn 이 던진 예외는 그 요청을 보낸 `test_client` 호출에서 다시 던진다(Flask TESTING 과 같은 모양).
  - `supervisor.ServerSupervisor(make_server, port)`: Dart 서버 프로세스 안에 같은 라우트의 감시 대상 서버를 그 포트로 띄운다.
    `.srv.close()` = 그 서버를 강제로 닫기, `.restarts`·on_event 는 Dart 값. `AutoBackup(clock=)` 은 tick 마다 Python 시계 값을 넘긴다.
  - `pickup.assign_code(c, oid)` 는 테스트가 Python 연결의 열린 트랜잭션을 넘기므로 대역이 같은 규칙으로 그 연결 위에서 실행한다
    (커밋 전 행은 Dart 연결에서 안 보임). 부분 고유 인덱스는 Dart ensure_schema 가 만든다.
  - `play.abandon_session(sid, owner_ok)`: 대역이 세션 행으로 owner_ok 를 계산해 참/거짓을 넘긴다.
  - `app.url_map.iter_rules()` → `POST /__test/rpc {"fn": "app.url_rules"}` (web.dart `App.ruleList()`).
  - 요청 경로의 비ASCII 문자는 werkzeug 처럼 퍼센트 인코딩해 보낸다.

테스트 훅 (`CG_TEST_HOOKS=1` 일 때만, 아니면 404 — **운영에서는 절대 켜지 않는다**):
`POST /__test/clock {"advance": 초}`, `POST /__test/reload_modules`, `POST /__test/rpc {"fn": "모듈.함수", "args": [], "kwargs": {}}`
또는 `{"get": "모듈.상수"}`, 요청 헤더 `X-CG-Test-Remote-Addr`(접속 주소 흉내, 관리자 PIN 보기의 localhost 제한 검사용).

## 5. Python 판과 다른 점 (의도한 것)

- **세션 쿠키 형식**: 이름(`xmas_session`)·속성(HttpOnly, SameSite=Lax, Path=/, 3일, 요청마다 갱신)은 같지만 서명 형식이
  Flask(itsdangerous)와 다르다. 서버를 Python ↔ Dart 로 바꾸면 **학생·선생님은 한 번 다시 로그인**해야 한다(기록·코인은 DB 에 그대로).
  서명 키는 같은 DB 설정 `secret_key` 를 쓴다. 비밀번호 해시(pbkdf2)·PIN 암호(Fernet, `<데이터>/pin.key`)는 그대로 호환된다.
- **게임 모듈 entry 파일 검사**: 프로그램 폴더의 기본 게임과 Dart(Flutter) 게임 패키지(`pubspec.yaml` 또는 `lib/` 가 있는 폴더)는
  `entry`(game.js) 파일이 없어도 된다. `games_extra` 의 예전 JS 게임만 entry 파일을 확인한다. 결과 검증 규칙(validation)이 없으면
  활성화할 수 없다는 규칙은 모든 모듈에 그대로다.
- `/api/play/<id>/info` 의 `game` 에 `module` 키가 추가되었다(Flutter 게임 로더용, 예전 키는 모두 그대로).
- 이미지 처리: Pillow 대신 `image` 패키지(4.13.1, WebPEncoder 있음 → `_s.webp`/`_p.webp` 파일명 규칙 그대로). 픽셀 단위 결과는 다를 수 있다.
- QR PNG: 같은 내용·같은 오류 정정 수준(M)·같은 칸 크기지만 픽셀이 Python qrcode 와 똑같지는 않을 수 있다(마스크 선택 차이).
- 네트워크 주소(LAN IP)는 Dart 에서 비동기로만 알 수 있어 시작 시와 60초마다 미리 읽어 둔다(`netinfo.refreshLanIps`).
- 응답에 `Server: ChristmasGame2026` 헤더가 붙는다(waitress 의 ident 와 같은 역할). 그 밖의 보안 헤더는 Python after_request 와 같다.
- 오류 페이지(404/405/500 HTML)는 Werkzeug 문구를 흉내 냈지만 바이트 단위로 같지는 않다.
