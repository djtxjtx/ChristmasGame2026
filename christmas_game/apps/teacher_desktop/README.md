# cg_teacher_desktop — 교사용 데스크톱 앱 (v4.0, macOS · Windows)

예전 `ChristmasGame.exe`(Python tkinter 런처 + 브라우저 관리자 화면)를 대신하는 Flutter 데스크톱 앱이다.

- **서버 내장**: `packages/server`(Dart 로 옮긴 서버)를 앱 안의 **백그라운드 isolate** 에서 돌린다. `0.0.0.0:<포트>`(기본 8080)로 학생 휴대폰 요청을 받는다.
- **서버 상태 창**: tkinter 런처의 모든 기능(시작/중지, 학생 접속 주소, 연결 테스트, 랭킹 대형 화면, 데이터 폴더, 방화벽 안내, 절전 방지, 자동 재시작, 10분 자동 백업, IP 변경·배터리·태그 재기록 경고, 자동 실행 체크, 상태 줄).
- **관리자 화면**: Flutter 로 만든 화면. 앱이 자기 서버를 `http://127.0.0.1:<포트>` 로 부른다(관리자 REST API·세션 쿠키·`X-CG` 헤더 그대로) → 보안 규칙이 브라우저 관리자 화면과 똑같다. 메뉴별 상태는 [SCREENS.md](SCREENS.md).

## 실행

```bash
cd christmas_game/apps/teacher_desktop
flutter run -d linux            # 개발(이 저장소 안에서는 packages/server/assets 를 프로그램 폴더로 자동 사용)
flutter run -d macos | -d windows

# 실행 인자 (설치본도 같음)
cg_teacher_desktop [--port 8080] [--host 0.0.0.0] [--data-dir 경로] [--program-dir 경로] [--no-autostart-server]
```

창이 뜨면 0.3초 뒤 서버를 자동으로 시작한다(예전과 같음). 창을 닫을 때 서버가 켜져 있으면 확인을 묻는다.

## 서버를 어디서 돌리나 — 백그라운드 isolate (선택 이유)

| | 같은 isolate | **백그라운드 isolate (선택)** |
|---|---|---|
| 화면이 바쁠 때(큰 표, 저장 창, 그림) | 학생 요청이 밀림 | 영향 없음 |
| 서버의 동기 작업(SQLite FFI, `VACUUM INTO` 백업, 엑셀·zip 생성) | 그동안 화면 멈춤 | 화면은 그대로 |
| 서버 전역 상태(`Config.instance`, DB 연결, 세션 키, 테스트 시계) | 화면과 한 메모리 | isolate 마다 따로 → 섞이지 않음 |
| 화면 ↔ 서버 | 함수 호출 | `SendPort` 메시지(명령 몇 개) + **HTTP** |

- 엔진 isolate: `lib/src/engine/engine_isolate.dart` — `Config.init` → `bootstrap.initAll`(시작 백업·스키마·마이그레이션) →
  `ServerSupervisor`(500ms 감시, 멈추면 같은 포트로 3초 안에 재시작, `logs/server.log`) + `AutoBackup`(10분, `backups/auto` 최근 24개) +
  1분 정리(멈춘 세션 정리·최종 순위 확정·자동 백업·LAN IP 갱신) — `bin/server.dart` 와 같은 일.
- 화면 쪽 핸들: `lib/src/engine/server_engine.dart` (`EngineApi`: init/start/stop/status/setSetting/adminPasswordSet/backupNow/simulateCrash).
- 관리자 화면은 엔진 isolate 를 직접 부르지 않고 HTTP 로만 쓴다(`lib/src/api/api_client.dart`). 예외: "관리자 비밀번호가 이미 있나"(최초 설정 화면을 고르는 데만)와 서버 상태 줄.
- 상태 줄의 배터리 확인(Windows powershell, 동기 ~1초)은 서버 isolate 를 막지 않도록 화면 쪽에서 비동기로 한다(`power.dart`).

### 절전 방지 · 배터리 · 자동 실행 (`lib/src/engine/power.dart`)

| OS | 절전 방지 | 배터리 경고 | 컴퓨터 시작 시 자동 실행 |
|---|---|---|---|
| Windows | 서버 패키지 FFI `SetThreadExecutionState(ES_CONTINUOUS\|ES_SYSTEM_REQUIRED)` — 스레드 단위 설정이라 OS 스레드가 고정된 **화면 isolate** 에서 부름. 화면 꺼짐은 허용 | powershell `PowerLineStatus` | 시작프로그램 폴더 바로가기(서버 패키지 `setAutostart`, 기본 꺼짐) |
| macOS | `/usr/bin/caffeinate -i -w <앱 PID>` 프로세스 (네이티브 코드 없이, 앱이 죽으면 함께 끝남). 서버 중지 때 종료 | 표시 안 함 | 미지원 — 시스템 설정 > 일반 > 로그인 항목 안내 |
| Linux(개발·테스트) | 하지 않음 | 표시 안 함 | 미지원 |

Windows·macOS 실기 확인은 아직 하지 않았다(미검증).

## 데이터 폴더 (학생 기록 — 프로그램과 분리)

서버 `Config` 규칙 그대로: `--data-dir` → `CG_DATA_DIR` → 기본값
- Windows `%LOCALAPPDATA%\ChristmasGame2026`
- macOS `~/Library/Application Support/ChristmasGame2026`
- Linux `~/.christmasgame2026`

예전 Python 판의 `christmas.db`·`uploads/`·`backups/`·`pin.key` 를 **그대로** 쓴다(비밀번호 해시·PIN 암호 호환. 세션 쿠키 형식만 달라 학생·선생님은 한 번 다시 로그인 — packages/server/PORTING.md 5절).
앱 화면 설정(도움 요청 알림음 끄기, 마지막 메뉴)은 `teacher_desktop.json` 에 저장한다(예전 브라우저 localStorage 대신). 인쇄는 **PDF** 가 기본이다(`lib/src/print/`, `pdf`·`printing` 패키지): 앱 안 미리보기 → 운영체제 인쇄 창 또는 [PDF로 저장].
예비 경로인 서버 HTML 인쇄 페이지는 `export/print_*.html` 로 저장해 브라우저로 연다. 인쇄물 목록·규칙은 [SCREENS.md](SCREENS.md) "인쇄 (PDF)".

### PDF 인쇄 메모

- 글꼴: `assets/fonts/print/CGKorean*.ttf`, `CGKoreanExt*.ttf` — 학생 웹의 Pretendard 서브셋(CFF)을 `pdf` 패키지가 읽는 TrueType 으로 바꾼 것
  (`python3 tool/fonts/make_print_ttf.py`, 글꼴 안 이름도 CGKorean* 으로). **SIL Open Font License 1.1** — `assets/fonts/print/Pretendard-LICENSE.txt`,
  앱 라이선스 목록(LicenseRegistry)과 PDF 문서 정보(Subject)에 고지. PDF 에는 쓴 글자만 들어간다.
- `pdf` → `barcode` 2.2.9 가 `qr ^3` 만 받아 작업 공간(`qr` 4.0.1)과 충돌 → qr 4 로 고친 사본 `christmas_game/third_party/barcode` 를 루트 `dependency_overrides` 로 쓴다(third_party/README.md).
- `printing` 플러그인: Linux·Windows 빌드는 CMake 단계에서 PDFium 바이너리를 내려받는다(빌드 컴퓨터에 인터넷 필요, 실행 때는 필요 없음). Linux 빌드 확인함. Windows·macOS 빌드·**실제 프린터 출력은 미검증**.
- 확인: `flutter test test/print_test.dart && python3 tool/verify_print_pdfs.py` → 용지(A4/A5)·글꼴 포함·한글 글자·OpenCV 로 모든 QR 해독, `screenshots/print_*.png`.

## 프로그램 폴더 (설치본이 함께 싣고 다니는 리소스)

서버가 읽는 리소스는 Flutter asset 이 아니라 **실행 파일 옆의 일반 폴더**로 싣는다. 이유: 서버는 실제 파일 경로가 필요하고(정적 파일 응답,
`games/<모듈>/` 하위 폴더 통째로, 게임 모듈 변경 감지), Flutter asset 은 하위 폴더를 하나하나 pubspec 에 적어야 하며 macOS 에서는 App.framework 안에 들어간다.

```
program/
  seed/     초기 구성안 (packages/server/assets/seed)
  static/   예전 HTML 화면 — /teacher, /board, /admin(원격 관리), 인쇄 템플릿 (packages/server/assets/static)
  games/    게임 모듈 리소스 — <모듈>/manifest.json + assets/ + 맨 위 *.json (packages/games, Dart 코드 제외)
  web/      학생용 Flutter 웹 빌드 (apps/student_web/build/web)
```

위치와 찾는 순서 (`lib/src/engine/program_dir.dart`):
1. `--program-dir` → 2. `CG_PROGRAM_DIR` →
3. 설치본: Windows·Linux `<실행 파일 폴더>/program/`, macOS `ChristmasGame2026.app/Contents/Resources/program/` →
4. 개발 실행: 현재 폴더(또는 실행 파일 폴더)에서 위로 올라가며 `packages/server/assets/seed` 를 찾음(게임은 서버 Config 가 `packages/games` 로 찾음).

추가 게임은 예전처럼 데이터 폴더 `games_extra/` 에 넣는다(설치본을 바꾸지 않음).

### 배포본 만들기

```bash
cd christmas_game/apps/student_web && flutter build web --no-web-resources-cdn   # (학생 웹 담당 절차)
cd ../teacher_desktop
dart run tool/stage_program.dart        # → build/program (seed·static·games·web)
flutter build windows                   # Windows: CMake install 이 build/program → <번들>/program 복사
flutter build linux                     # Linux(개발 확인용): 같은 방식
flutter build macos                     # macOS: 아래 Run Script 필요
```

`windows/CMakeLists.txt`·`linux/CMakeLists.txt` 끝의 "ChristmasGame2026: 프로그램 폴더" 블록이 복사를 한다(`build/program` 이 없으면 경고만).

**macOS 빌드 (미검증, Xcode 에서 한 번 설정):** Runner 타깃 > Build Phases > "+" > New Run Script Phase 를 "Embed Pods Frameworks" 뒤에 두고:

```bash
SRC="${SRCROOT}/../build/program"
DST="${BUILT_PRODUCTS_DIR}/${CONTENTS_FOLDER_PATH}/Resources/program"
if [ -d "$SRC/seed" ]; then rm -rf "$DST"; mkdir -p "$DST"; cp -R "$SRC/" "$DST/"; else echo "warning: build/program 없음 (dart run tool/stage_program.dart)"; fi
```

sqlite3 는 서버 패키지의 build hook(native assets)으로 번들 `lib/`(macOS 는 Frameworks)에 자동으로 들어간다.
macOS 는 샌드박스(App Sandbox)를 쓰면 데이터 폴더·포트 바인딩 권한(`com.apple.security.network.server`)이 필요하다 — 배포 서명 단계에서 정할 것(미검증).

## 원격 관리 정책 (예전과 동일)

- 이 컴퓨터의 관리자 화면 = 이 앱. 앱은 localhost 로 접속하므로 "서버 컴퓨터에서만" 기능(최초 관리자 비밀번호 설정, 학생 PIN 확인, 로그인 카드 인쇄, 명단 등록 결과 파일)을 쓸 수 있다.
- 다른 기기(선생님 휴대폰·다른 PC)는 예전처럼 관리자 비밀번호로 `/teacher`, `/admin/pickup`, `/admin`(브라우저 관리자 화면)을 쓴다. 서버 규칙은 바꾸지 않았다(최초 설정·PIN 확인은 localhost 만, 로그인 5회 실패 1분 대기, 비밀번호 변경 시 다른 기기 로그아웃, 변경 요청은 `X-CG` 헤더 필수). legacy 에 원격 관리를 끄는 설정은 없으므로 새로 만들지 않았다.
- 학생 휴대폰용 화면(학생 웹)에는 관리자 화면이 없다.
- **선물 수령 웹캠 QR**: 앱에는 넣지 않았다(Windows·macOS 둘 다 오프라인으로 되는 Flutter 카메라+QR 플러그인이 없음: `camera` 는 macOS 미지원, `mobile_scanner` 는 Windows 미지원). 앱의 [선물 수령]은 번호 입력·USB 바코드/QR 스캐너(키보드처럼 입력 + Enter)로 처리하고, 웹캠이 필요하면 [📷 웹캠으로 QR 읽기 (브라우저)]가 이 컴퓨터 브라우저로 `http://localhost:포트/admin/pickup`(legacy jsQR, 오프라인, localhost 라 카메라 허용)을 연다. 실제 웹캠·스캐너 실기 확인은 하지 않았다(미검증).

## 테스트

```bash
cd christmas_game/apps/teacher_desktop
flutter analyze
flutter test                                              # 위젯 테스트(가짜 엔진·가짜 서버): 상태 창, 최초 설정, 로그인, 셸, 배지, 확인 창
xvfb-run -a flutter test integration_test/app_test.dart -d linux
#   실제 서버 isolate + 빈 포트 + 임시 데이터 폴더: 서버 시작 → 관리자 비밀번호 설정 → 로그아웃/틀린 비밀번호/로그인
#   → 대시보드 → 학생 HTTP 가입이 KPI 에 반영 → 서버 강제 종료 후 자동 재시작(같은 포트, 세션 유지, server.log) → 종료
#   DISPLAY 와 ImageMagick `import` 가 있으면 screenshots/ 에 화면 저장 (CG_SCREENSHOT_DIR 로 바꿀 수 있음)
xvfb-run -a flutter test integration_test/admin_flows_test.dart -d linux
#   실제 서버: 학생 내역 → 코인 지급(UI) → 학생 교환 신청(HTTP) → [교환 승인] 선택 승인 확인 창 → 승인 → [선물 수령] 번호 → 수령 완료
#   → [학생] 명단 CSV 미리보기·고치기·다시 검사·등록 → PIN 확인
xvfb-run -a flutter test integration_test/settings_screens_test.dart -d linux
#   실제 서버: [협찬·홍보] 협찬사 추가(로고 업로드·슬롯)·zip 내보내기/가져오기·휴대폰 미리보기 페이지 → [랭킹 학년대] 변경
#   → [도움말 번역] 수정 → [운영 설정] Wi-Fi QR
flutter build linux
```

## 폴더

```
lib/main.dart                 실행 인자 → buildTeacherApp
lib/src/app.dart              엔진 띄우기·ProviderScope·RootScreen(서버 상태 | 관리자), 창 닫기 확인
lib/src/engine/               engine_isolate.dart(서버 isolate), server_engine.dart(화면 쪽 핸들), program_dir.dart, power.dart
lib/src/api/api_client.dart   관리자 REST 클라이언트 (쿠키·X-CG·need_confirm·업로드·다운로드)
lib/src/state/                Riverpod: providers, server_controller, admin_auth, admin_badges(도움 요청·승인 대기), admin_nav, prefs
lib/src/screens/              화면 1개 = 파일 1개 (admin_menu.dart 가 메뉴 목록)
lib/src/panels/               여러 화면이 함께 쓰는 패널 (도움 요청, 전체 공지, 행사 상태, 인증서 설정, 학년대 랭킹)
lib/src/widgets/              공용 위젯 (CgTable, confirmDialog, toast, 이미지 업로드, 입력칸, Panel/Note/Kpi, PollingMixin)
lib/src/util/                 ko_format.dart(한국어 날짜), files.dart(저장 창·인쇄 페이지·브라우저)
tool/stage_program.dart       프로그램 폴더 만들기
test/, integration_test/      테스트
screenshots/                  통합 테스트 화면
```
