# test_migration — Python 판 데이터 폴더를 v4.0(Dart 서버·교사용 앱)이 그대로 쓰는지 확인

행사 컴퓨터에는 예전 `ChristmasGame.exe`(Python) 가 남긴 데이터 폴더(`christmas.db`, `pin.key`, `uploads/`, `backups/`)가 있다.
v4.0 은 이 폴더를 **고치지 않고 그대로** 열어야 하고, 문제가 생기면 예전 Python 판으로 **되돌아갈 수** 있어야 한다.
이 폴더의 시험은 그것을 실제 HTTP 로 확인한다.

## 실행

```bash
cd christmas_game/test_migration
python3 run_migration_test.py                  # 1~5단계 전부 (약 4분 + 교사용 앱 빌드)
python3 run_migration_test.py --skip-teacher   # 1~4단계만 (약 2분 30초)
bash teacher_app_test.sh .work/python_final .work/teacher_expect.json   # 5단계만 다시

cd ../packages/server && dart test test/legacy_data_dir_test.dart        # 6단계 (macOS 예전 폴더)
```

필요한 것: Python 3 + `legacy_python/requirements.txt`(flask, cryptography, Pillow, requests), Dart/Flutter SDK
(`CG_DART`, `FLUTTER` 로 경로 지정 가능), 5단계는 `xvfb-run`(기본 화면 번호 `:84`, `CG_XVFB_DISPLAY`)과 리눅스 데스크톱 빌드 도구.

결과: 화면에 `[PASS]/[FAIL]`, 끝에 `결과: N/N 통과`. 자세한 것은 `.work/report.json`. 실패가 하나라도 있으면 종료 코드 1.

마지막 실행(2026-12-14, Linux): **182/182 통과**(약 160초, 교사용 앱 통합 테스트 포함). `legacy_python` 에서 `CG_TARGET=dart python -m pytest -q tests/test_*.py` → 143 passed, `packages/server` 의 `dart test` → 57 passed.
`.work/` 에는 각 단계의 데이터 폴더·서버 로그가 남는다(다음 실행 때 지워짐). `.dart_build/` 는 Dart 서버 실행 파일 캐시,
`.teacher_ws/` 는 교사용 앱 시험용 작업 공간 사본(공용 `build/linux` 와 겹치지 않게).

## 단계

| 단계 | 내용 |
|---|---|
| 1 | **예전 데이터 폴더 만들기** (`mig_lib.make_old_data_dir`): v3.1 무렵 스키마(나중에 추가된 열·표 없음), 예전 학년 `고등학생`·`성인`, 예전 난이도 키(`elem_low/elem_high/middle`), GAME10 = `산타의 비밀 방`(기록 있음). → **Python 서버**가 시작하며 옮김(시작 백업 → 열 추가 → 단계 v6 → 데이터 교체 v3.3: 비밀 방 보관·기록 유지). → **Python 의 정상 HTTP API 만으로** 행사 진행 (`build_legacy.py`): 관리자 비밀번호, 운영 모드·단계 이름/학년 연결·학년대·도움말 번역(ko/ru/zh)·Wi-Fi·행사 정보·주최/학원 로고, 학생 32명(회원가입 20 + 명단 등록 8(자동 PIN 포함) + 예전 4, 학년 확인 필요 1명 남김), 게임 124판(별 0~3, 한 단계 쉽게/어렵게, 일시정지, 거절·포기), 선생님 지급·취소·현실 대결, 상품 5(PNG·WebP 사진), 교환 대기·승인(일괄/개별)·거절·학생 취소·수령(번호/주문), 협찬사 4 + 복제·보관 + 등급·슬롯·순서·기간, 로고 PNG(투명)·JPG·WebP, 숨은 보물 3, 공지·빠른 공지, 도움 요청, require_token 태그·새 카드·현실 게임 태그, 등록 도우미(휴대폰) 확인·관리자 확인, 로그인 카드 재발급, [행사 종료] → 최종 순위 확정 → 다시 계산 → 시상 3단계 공개 → 종료 후 수령. 그다음 **Python 응답을 저장**(`capture.py`)하고 Python 을 끈다. |
| 2 | **같은 폴더로 Dart 서버**: 시작 백업이 생기고 그 내용 = 바꾸기 전 DB, 스키마는 추가만(sqlite_master 비교), 모든 표 행 수 그대로, 학생 32명 원래 PIN 로그인, 관리자 비밀번호(틀린 것 401), PIN 보기(localhost, `pin.key` Fernet) = 원래 PIN, **관리자 JSON 31개·공개 7개·학생 32명×11개·수령 번호 조회·CSV 4개 = Python 응답**, 업로드 파일 18개(로고 s/p, 주최·학원 로고, 상품 사진) 바이트 같음, `/l/<토큰>` 11개 로그인, require_token 태그, Python 세션 쿠키 → 오류 없이 재로그인 요구. 그리고 Dart 로 새 데이터를 쓴다(가입·게임 보상·지급·로그인 카드·로고 교체·관리자 비밀번호 변경). |
| 3 | **Python 으로 되돌아가기**: Dart 가 쓴 폴더로 Python 시작 → 바뀐 관리자 비밀번호, 학생 33명 로그인, 학생 기록·PIN 보기(Dart 가 암호화한 PIN 포함)·학년대 최종 랭킹·협찬 설정·Dart 가 올린 로고 = Dart 마지막 값, Dart 로그인 카드, 로그에 Traceback 없음. |
| 4 | **예전 스키마 DB 를 Dart 가 직접 옮기기**: 1단계 시작 전 원본 사본을 Python·Dart 가 각각 옮김 → 둘 다 추가만·백업 3종(시작·단계 v6·데이터 교체 전), Dart 시작 백업 = 예전 원본, 학년 확인 필요·난이도 키·비밀 방 보관·기록 유지, 두 결과의 스키마·색인·행 수·**모든 표 내용**(시각·무작위 토큰·백업 경로만 다름)·API 응답 같음. |
| 5 | **교사용 데스크톱 앱** (`teacher_app/legacy_data_test.dart`, `teacher_app_test.sh`): 2단계 전 사본으로 앱 내장 서버 시작(시작 백업) → 최초 설정이 아니라 로그인 화면, 예전 비밀번호 로그인 → 대시보드 KPI = Python 값 → [학생] 표에 32명 모두, PIN [확인] = 원래 PIN(+ 32명 전부 API) → [협찬·홍보] 협찬사 목록·로고 그림(밝은/어두운 배경)·보관 목록. 화면은 `.work/teacher_screenshots/`. |
| 6 | **macOS 예전 폴더**: 아래. |

## 알려진 차이 (데이터와 무관, 비교에서 뺌)

- 시각에 따라 바뀌는 값: `updated`, `now`, `last_seen`, `server_time`, `busy_since`(혼잡 시작 시각 = 서버 메모리), `elapsed_sec`(행사 종료 후 지난 초), `cooldown_left`(도움 요청 대기 남은 초).
- 게임 모듈 `version`·`?v=` 지문: 프로그램 폴더가 다르다(Python = `legacy_python/games` 의 game.js, Dart = `packages/games`). `/api/play/<id>/info` 의 `game.module` 은 Dart 에만 있다(PORTING.md 5절).
- CSV `Content-Type`: Python(Flask)은 `text/csv; charset=utf-8; charset=utf-8`(두 번 붙음), Dart 는 한 번. 같은 뜻으로 본다.
- 세션 쿠키 형식이 달라 서버를 바꾸면 학생·선생님은 **한 번 다시 로그인**(PORTING.md 5절). 시험은 500 없이 401 인지 확인한다.
- 4단계: 두 폴더를 각자 옮겨서 옮긴 시각·백업 파일 이름·폴더 경로·새로 생긴 태그(REAL01) 토큰·관리자 비밀번호 해시(salt)가 다르다.

참고(legacy 의 동작, 고치지 않음): `python -m app.main --headless --port N` 은 시작 백업 **없이** `init_all` 을 먼저 돌리고 설정 `port` 를 N 으로
덮어쓴다(옮기기 전 백업은 단계 v6·데이터 교체 백업이 대신함). 그래서 이 시험은 Python 을 `--port` 없이(설정 port 로) 띄운다.

## macOS 데이터 폴더 (예전 `~/.christmasgame2026` → v4 `~/Library/Application Support/ChristmasGame2026`)

Python 판은 Windows 가 아니면 `~/.christmasgame2026` 을 썼다. v4 는 macOS 에서 `~/Library/Application Support/ChristmasGame2026` 을 쓴다
(Windows `%LOCALAPPDATA%\ChristmasGame2026`, Linux `~/.christmasgame2026` 은 예전과 같음).
이번에 `packages/server/lib/src/config.dart` 에 처리를 넣었다 — 교사용 앱도 같은 `Config.init` 을 쓰므로 함께 적용된다.

- `--data-dir`·`CG_DATA_DIR` 가 없고, macOS 이고, 새 기본 폴더가 **아직 없고**, 예전 폴더에 `christmas.db` 가 있을 때만 한 번:
  - `CG_LEGACY_DATA=copy` (기본): 예전 폴더 전체(DB·-wal·-shm·pin.key·uploads·backups)를 `<새 폴더>.copying-<pid>` 에 복사한 뒤 이름을 바꿔 새 폴더로 쓴다.
    새 폴더에 `COPIED_FROM_PYTHON.txt`(원본 위치·되돌아가는 법). 복사 실패 시 반쯤 만든 폴더를 지우고 예전 폴더를 그대로 쓴다.
  - `CG_LEGACY_DATA=use`: 예전 폴더를 그대로 데이터 폴더로 쓴다(Python 판으로 되돌아가도 같은 데이터 — 3단계로 확인된 방식).
  - `CG_LEGACY_DATA=ignore`: 아무것도 하지 않음.
- 예전 폴더는 **어떤 경우에도 지우거나 고치지 않는다.** 무엇을 했는지는 `Config.legacyNotice`(서버 시작 출력에 한 줄).
- 주의: copy 후 Python 판으로 되돌아가면 예전 폴더(복사 시점의 데이터)를 보게 된다 → 되돌아갈 때는 Python 을 `CG_DATA_DIR=<새 폴더>` 로 실행하거나
  새 폴더 내용을 예전 위치로 복사한다. 복사는 Python 판이 꺼져 있을 때 해야 한다(켜져 있으면 쓰는 중인 DB 를 복사할 수 있음).
- 시험: `packages/server/test/legacy_data_dir_test.dart` (임시 HOME 으로 copy/use/ignore, 두 번째 실행, 원본 바이트 그대로, `Config.init(macOS: true)` 흉내).

## 미검증

- 실제 **Windows**(`%LOCALAPPDATA%`)·**macOS**(`~/Library/Application Support`, 실제 `~/.christmasgame2026` 복사) 경로에서의 실행. 이 시험은 Linux 에서만 돌렸고,
  macOS 처리는 운영체제를 흉내 낸 단위 테스트로만 확인했다. Windows 는 Python 판과 경로가 같아 별도 처리가 없다.
- 실제 행사 컴퓨터에서 오래 쓴 대용량 DB(수백 명·수천 판), 예전 `ChristmasGame.exe`(PyInstaller) 가 만든 실제 폴더. 예전 스키마는 legacy 코드의
  `ADDED_COLUMNS`·모듈 표 목록을 거꾸로 따라 만든 것이다(v3.1 이전 실제 파일로 확인하지 않음).
- 교사용 앱은 Linux 데스크톱 빌드 + Xvfb 로만 확인(Windows·macOS 빌드 미검증).
