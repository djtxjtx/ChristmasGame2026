# 관리자 화면 목록 (apps/teacher_desktop)

메뉴 순서는 `lib/src/screens/admin_menu.dart`. 화면 1개 = `lib/src/screens/<이름>_screen.dart` 파일 1개. 상태: ✅ 완료, ⬜ placeholder(TODO).

| 메뉴 (key) | 파일 | 상태 |
|---|---|---|
| 대시보드 (`dash`) | `dashboard_screen.dart` | ✅ 완료 |
| 교환 승인 (`orders`) | `orders_screen.dart` | ✅ 완료 |
| 선물 수령 (`pickup`) | `pickup_screen.dart` | ✅ 완료 |
| 학생 (`students`) | `students_screen.dart` | ✅ 완료 |
| 코인·별 지급 (`awards`) | `awards_screen.dart` | ✅ 완료 |
| 미니게임 관리 (`games`) | `games_screen.dart` | ✅ 완료 |
| NFC 태그 관리 (`tags`) | `tags_screen.dart` | ✅ 완료 |
| 상품 (`products`) | `products_screen.dart` | ✅ 완료 |
| 협찬·홍보 관리 (`promo`) | `promo_screen.dart` | ✅ 완료 |
| 행사 종료·시상·결과 (`event`) | `event_results_screen.dart` | ✅ 완료 |
| 네트워크 설정 (`network`) | `network_settings_screen.dart` | ✅ 완료 |
| 운영 설정 (`operation`) | `operation_settings_screen.dart` | ✅ 완료 |
| 학년·단계 (`levels`) | `levels_screen.dart` | ✅ 완료 |
| 랭킹 학년대 (`rank_groups`) | `rank_groups_screen.dart` | ✅ 완료 |
| 도움말 번역 (`help_texts`) | `help_texts_screen.dart` | ✅ 완료 |

레거시 브라우저 관리자 화면(`/admin`)의 메뉴 9개(대시보드·교환 승인·학생·코인·별 지급·미니게임 관리·NFC 태그 관리·상품·협찬·홍보 관리·네트워크·설정)는 모두 위 목록에 있다. "네트워크·설정" 한 화면에 있던 것은 네트워크 설정 / 운영 설정 / 학년·단계 / 랭킹 학년대 / 도움말 번역으로 나눴고, 대시보드에 있던 행사 종료 패널은 [행사 종료·시상·결과] 화면에도 모았다. `/admin/pickup`(pickup.html)은 [선물 수령]. 선생님 휴대폰 화면 `/teacher` 는 휴대폰용이라 서버 웹 화면 그대로 둔다(원격 관리).
🙋 도움 요청·📢 전체 공지는 legacy 에서도 따로 메뉴가 없고 대시보드 패널(admin_notice.js)뿐이라 별도 화면을 만들지 않았다(대시보드에 있음).
📱 휴대폰 화면 미리보기(320·375·430px, v4.0)는 [운영 설정]과 [협찬·홍보 관리]에서 연다(`panels/phone_preview_panel.dart`, 아래 운영 설정 참고).

## 화면 만드는 규칙 (여러 작업자가 동시에)

1. **자기 화면 파일만** 고친다. placeholder 파일의 `ScreenSpec` 에 옮길 기능·legacy 파일·API 가 적혀 있다. 다 만들면 `admin_menu.dart` 에서 그 줄의 `status: ScreenStatus.done` 을 붙이고 이 문서의 상태를 ✅ 로 바꾼다(이 두 줄만 다른 파일과 겹친다).
2. 여러 화면이 함께 쓸 패널은 `lib/src/panels/`, 일반 위젯은 `lib/src/widgets/` 에 **새 파일**로 만든다(기존 공용 파일을 바꿀 때는 다른 화면이 깨지지 않게 인자를 더하는 방식으로).
3. 화면은 `ConsumerStatefulWidget`. 서버 호출은 `ref.read(apiClientProvider)` 의 `get / post / postConfirm / upload / download` 만 쓴다(쿠키·`X-CG`·401 처리 포함). 응답은 `ApiResult`(`ok`, `error`, `message`, `r['키']`) — 키 이름은 legacy JS 와 같다.
4. 결과 알림은 `showResult(context, r, '성공 문구')`(legacy `result()`: 성공=토스트, 실패=오류 창), 짧은 알림 `showToast()`.
5. 확인: `confirmDialog(context, message: ...)` (legacy `confirm()`). 되돌릴 수 없는 일(학생 계정 삭제 등)은 `typeToConfirm: 학생이름` — 그대로 입력해야 버튼이 켜진다. 서버가 `need_confirm` 을 주는 변경은 `api.postConfirm(path, body, (msg) => confirmDialog(context, message: '⚠️ ' + msg))`.
6. 주기 새로 고침은 `with PollingMixin` + `startPolling(Duration(seconds: 5), load)` (화면을 떠나면 자동 정지). 입력칸이 있는 부분은 새로 고침과 분리(입력이 지워지지 않게 — 대시보드의 `EventSettingsPanel` 참고).
7. 표는 `CgTable(columns: [...], rows: [[String|num|Widget|null, ...]], numeric: {열번호})`. 상자 `Panel(title:)`, 안내 `Note.text(..., red:)`, 작은 글 `Muted`, 상태 `StatusTag`, 숫자 카드 `Kpi`, 버튼 줄 `RowWrap`, 제목 `ScreenTitle`.
8. 입력: 글자 수 제한 `LimitedTextField(maxLength:)`(legacy `limited()`), 숫자 `NumberField`. 이미지: `ImageUploadButton(api:, path:, fields:)` 또는 `pickImageFile()` (PNG/JPG/WebP, 5MB, SVG 불가). 관리자 세션이 필요한 그림(QR 등)은 `AdminImage(api:, path:)`.
9. 날짜·시간: `util/ko_format.dart` — `fmtT`(12. 24. 오후 03:07), `hhmm`, `hhmmss`, `koDate`, `ago`, `fmtElapsed`, `minSec`.
10. 파일: 내려받기 `saveDownload(api, path, suggestedName:, types: [xlsxType])`(저장 창), 인쇄 페이지 `openPrintPage(api, '/admin/print/...', dataDir:, name:)`, 공개 페이지 `openInBrowser('http://localhost:$port/board')`.
    **인쇄는 PDF 가 기본**: `printPdf(context, ref, (ps) => ps.<인쇄물>(...))` (`lib/src/print/print_service.dart`) → 미리보기 창 [인쇄]·[PDF로 저장]. `openPrintPage`(서버 HTML)는 예비 경로로 [브라우저로 열기] 같은 작은 버튼에만. 아래 "인쇄 (PDF)" 절 참고.
11. 다른 메뉴로 이동: `ref.read(adminNavProvider.notifier).go('students', {'search': 이름})` — 받는 화면은 `ref.read(adminNavProvider).arg` 를 읽는다.
12. CLAUDE.md 규칙 그대로: 협찬·게임 목록·학년대 이름 하드코딩 금지, 사용자 입력은 `Text` 로만(HTML 해석 없음), 자동 승인 금지, 학생 데이터 자동 삭제 금지, 행사 시간 제한·남은 시간 표시 금지.
13. 위젯 테스트는 `test/support/fakes.dart` 의 `FakeBackend.handle()` 에 자기 API 응답을 더하고 `fakeApp(b)` 로 띄운다.

## 인쇄 (PDF) — `lib/src/print/`

| 인쇄물 | `PrintService` 메서드 | 용지 | legacy HTML (예비) | 연결된 화면 |
|---|---|---|---|---|
| NFC 태그 안내 카드 | `tagCards({codes, style: card\|large, kind: all\|treasure\|normal})` | A4 2열/1열 | `/admin/print/tags` | ✅ 태그 화면 · ⬜ TODO 협찬 화면 |
| 회원가입(JOIN) 카드 (Wi-Fi QR + 가입 QR) | `joinCard()` | A4 | `/admin/print/tags?codes=JOIN` | ✅ 태그 화면 · ⬜ TODO 운영 설정 |
| 숨은 보물 카드 | `treasureList()` | A4 | `/admin/print/tags?kind=treasure` | ✅ 태그 화면(보물) |
| 로그인 카드 (8명/장, localhost 전용) | `loginCards(ids: [...])` / `loginCards(all: true)` | A4 | `/admin/print/login_cards` | ✅ 학생·명단 등록 |
| 입장 안내 포스터 (Wi-Fi QR) | `entrancePoster()` | A4 | `/admin/print/wifi` | ✅ 네트워크 설정 · ⬜ TODO 운영 설정(`panels/wifi_qr_panel.dart`) |
| 시상 명단 | `awardsList()` | A4 | `/admin/print/awards` | ✅ 대시보드·행사 종료(`panels/event_panel.dart`) |
| 미션 완주 인증서 | `certificates(ids:\|names:\|band:, doneOnly:)` | A5 | `/admin/print/certificates` | ✅ 대시보드·행사 종료(`panels/event_settings_panel.dart`) |
| 태그 기록 순서표 (+ 번호 스티커) | `tagOrderSheet(withStickers: true)` | A4 | `/admin/print/tag_order` | ✅ 태그 화면(등록 도우미) |
| 번호 스티커만 | `numberStickers()` | A4 | (순서표 2쪽) | ✅ 태그 화면(등록 도우미) |
| 미수령 선물 목록 | `unpickedList()` | A4 | `/admin/print/unpicked` | ✅ 교환 승인·선물 수령 |

- 데이터: 서버 `GET /api/admin/print_data/<tags|login_cards|poster|awards|certificates|tag_order|unpicked>` (`packages/server/lib/src/print_data.dart`) —
  HTML 인쇄 페이지와 같은 함수·규칙(태그 URL, 보물 QR 여부, 로그인 토큰 발급, 협찬 `print_card` 슬롯·노출 통계, localhost 전용).
- QR 은 `qr` 패키지로 PDF 안에 벡터로(로고 없음, 오류 정정 M, UTF-8 바이트). Wi-Fi QR 은 관리자 인쇄물(포스터·로그인 카드·JOIN 카드)에만.
- 글꼴: Pretendard 서브셋 CGKorean(+CGKoreanExt 대체) TTF — `assets/fonts/print/` (OFL, `tool/fonts/make_print_ttf.py`). 이모지는 PDF 에서 빠진다.
- **⬜ TODO (화면 담당자)**: 위 표의 TODO 자리에서 `openPrintPage(..., '/admin/print/tags'|'tag_order'|'wifi' ...)` 를 `printPdf(context, ref, (ps) => ps.tagCards())` 등으로 바꾸고, HTML 은 [브라우저로 열기] 작은 버튼으로 남긴다.
  태그 화면에서 체크한 태그만 인쇄하려면 `tagCards(codes: [...])`, 크게는 `style: TagCardStyle.large`.
- 확인: `flutter test test/print_test.dart && python3 tool/verify_print_pdfs.py` (용지·글꼴 포함·글자·OpenCV 로 모든 QR 해독, `screenshots/print_*.png`). 실제 프린터 출력은 미검증.

## 메뉴별 상세

### 대시보드 (`dash`) — `lib/src/screens/dashboard_screen.dart`

- 상태: ✅ 완료 — 도움 요청(배지·알림음 끄기·새 요청 토스트·가는 중/해결/학생 관리로 이동·해결 기록), 전체 공지(대상·시간·중요도·빠른 공지 편집·게시 중·기록), 관리자 알림, 혼잡 경고, 태그 재기록 경고, KPI 8개(미수령 경고 포함), 행사 패널, 보물 현황, 대형 화면, 선생님 휴대폰 QR, 게임별 현황(일시 중지·동시 접속 제한), 태그별 접속, 협찬 요약, 학년대별 랭킹+내보내기, 보상 유예·인증서
- legacy 원본:
  - `legacy_python/static/admin/admin.js  dashboard()`
  - `admin_notice.js (🙋 도움 요청 · 📢 전체 공지)`
  - `admin_rank.js dashboardPanel()`
  - `admin_event.js panel() · staticPanel()`
  - `admin_treasure.js dashPanel()`
  - `admin_tagsetup.js dashWarn()`
- API:
  - `GET  /api/admin/dashboard (5초)`
  - `GET  /api/admin/helpreq (5초, 전역) · POST /api/admin/helpreq/<id> {action: going|resolve}`
  - `GET  /api/admin/announce (5초) · POST /api/admin/announce · /announce/clear {id?} · /announce/quick {texts}`
  - `GET  /api/admin/rank_groups/stats (10초) · /api/admin/rank_groups/export.csv|xlsx`
  - `POST /api/admin/notices/dismiss {id}`
  - `POST /api/admin/games/<gid> {paused | max_concurrent}`
  - `POST /api/admin/event {action} · /api/admin/final/recalc · /api/admin/awards/next|reset`
  - `GET  /api/admin/final · POST /api/admin/final/certificate`
  - `GET  /api/admin/final/export.xlsx · /api/admin/final/backup.zip (저장 창)`
  - `GET  /admin/print/awards · /admin/print/certificates (인쇄 페이지)`
  - `GET  /api/admin/teacher_qr.png`
  - `GET  /api/admin/orders?status=pending (8초, 메뉴 배지)`

### 교환 승인 (`orders`) — `lib/src/screens/orders_screen.dart`

- 상태: ✅ 완료 — 하위 메뉴 [교환 승인 · 수령 처리 · 미수령 목록]. 상태(승인 대기 기본)·상품·학년대·이름 필터, 신청 표(보유·재고, 지난 승인 실패, 수령 번호, 거절 사유), 건별 승인·거절·수령 완료, 대기 중 전체 선택 → [선택 승인] 확인 창(건수·차감 코인 합계·상품별 차감·남는 재고·승인되지 않을 신청) → 결과 상자(건별 실패 사유) / [선택 거절] 사유 프리셋 + reason_max 자. 자동 승인 없음. 교환 신청 마감 안내, 미수령 배지·목록·PDF 인쇄(`panels/unpicked_panel.dart`), 처리 후 메뉴 배지 갱신. 위젯 테스트 `test/orders_pickup_test.dart`, 통합 `integration_test/admin_flows_test.dart`
- legacy 원본:
  - `legacy_python/static/admin/admin.js  orders()`
  - `legacy_python/static/admin/admin_orders.js (v3.6 일괄 승인·수령)`
  - `legacy_python/app/admin_api.py · app/pickup.py · app/shop.py`
- API:
  - `GET  /api/admin/orders?status=pending|approved|delivered|rejected|cancelled`
  - `POST /api/admin/orders/<id>/approve | reject {reason} | deliver`
  - `GET  /api/admin/order_batch/list`
  - `POST /api/admin/order_batch/preview {ids}`
  - `POST /api/admin/order_batch/approve {ids}  (서버가 1건씩 shop.approve)`
  - `POST /api/admin/order_batch/reject {ids, reason}`
  - `GET  /api/admin/pickup/unpicked`
  - `GET  /admin/print/unpicked (인쇄: openPrintPage)`

### 선물 수령 (`pickup`) — `lib/src/screens/pickup_screen.dart`

- 상태: ✅ 완료 — `panels/pickup_panel.dart`(교환 승인 > 수령 처리와 공용): 5자리 수령 번호 또는 `#주문번호` + Enter → 학생 카드 → [✅ 수령 완료] / 빈 칸 Enter / 같은 번호 다시 → 완료, 빠른 연속 스캔(이 컴퓨터에 기억), 입력 순서대로 처리, 최근 처리 15줄. USB 바코드·QR 스캐너(키보드 웨지) 그대로. **웹캠은 앱에 넣지 않음** — Windows·macOS 둘 다 오프라인으로 되는 Flutter 카메라+QR 플러그인이 없어(camera 는 macOS 미지원, mobile_scanner 는 Windows 미지원), [📷 웹캠으로 QR 읽기 (브라우저)]가 이 컴퓨터 브라우저로 http://localhost:포트/admin/pickup(legacy jsQR, 오프라인)을 연다(브라우저 관리자 로그인 필요). 미수령 n건 + 목록·인쇄(15초). 통합 테스트로 실제 수령 확인
- legacy 원본:
  - `legacy_python/static/admin/pickup.html · pickup.js · pickup.css`
  - `legacy_python/app/pickup.py`
- API:
  - `GET  /api/admin/pickup/lookup?code=<5자리>`
  - `POST /api/admin/pickup/complete {code, order_id}`
  - `GET  /api/admin/pickup/unpicked`

### 학생 (`students`) — `lib/src/screens/students_screen.dart`

- 상태: ✅ 완료 — 이름 검색(도움 요청에서 넘어온 이름) + 학년대 필터 + 학생 표, 학년 바꾸기(확인 창, '확인 필요' 표시), 비밀번호 확인(앱 = localhost)·재설정·잠금 해제, 로그인 카드 다시 발급(→ 인쇄 묻기), 사용 중지/재개, 내역·지급 창 → [이 학생에게 코인·별 지급]이 [코인·별 지급]으로 그 학생을 골라 이동(`arg['preselect']`), 삭제(이름 그대로 입력, 서버가 직전 백업). `panels/roster_panel.dart`: 로그인 QR 사용/현장 회원가입 스위치, 명단 양식(.xlsx/.csv) 저장, 파일 → 미리보기(빨간 칸)·칸 고치기·다시 검사·등록(확인 창)·결과 파일 저장(xlsx/csv)·새 학생 로그인 카드 인쇄, 학생 골라 로그인 카드 인쇄(PrintService PDF)
- legacy 원본:
  - `legacy_python/static/admin/admin.js  students(), showLedger()`
  - `legacy_python/static/admin/admin_roster.js (명단 등록·로그인 카드)`
  - `legacy_python/static/admin/admin_rank.js  bandFilter()`
- API:
  - `GET  /api/admin/students  (can_view_pin = localhost → 앱에서는 true)`
  - `POST /api/admin/students/<sid> {grade | pin | unlock | disabled}`
  - `GET  /api/admin/students/<sid>/pin (localhost 전용)`
  - `POST /api/admin/students/<sid>/delete {confirm_name}`
  - `GET  /api/admin/students/<sid>/ledger`
  - `POST /api/admin/students/<sid>/login_card/reissue`
  - `GET  /api/admin/roster/template.csv|xlsx · /api/admin/roster/status`
  - `POST /api/admin/roster/preview|validate|register (multipart file)`
  - `GET  /api/admin/roster/result/<rid>.<fmt>`
  - `GET  /admin/print/login_cards?ids=… (localhost 전용, openPrintPage)`
  - `GET  /api/admin/rank_groups (학년대 필터)`

### 코인·별 지급 (`awards`) — `lib/src/screens/awards_screen.dart`

- 상태: ✅ 완료 — ① 활동 선택/직접 입력 + 코인·별(음수 = 회수) + 메모, ② 이름 검색·학년 필터·보이는 학생 모두 선택·선택 해제 → 확인 창 → 지급(request_key 중복 방지, 일부 제외 알림), 현실 활동 목록 관리(추가·삭제 확인·목록 저장), 최근 지급 기록 + 취소, 최근 코인 대결 목록 + 진행 중 대결 정리(취소) — 대결 시작·판정은 /teacher(선생님 휴대폰) 그대로
- legacy 원본:
  - `legacy_python/static/admin/admin.js  awardsTab(), showLedger()`
  - `legacy_python/app/awards.py`
- API:
  - `GET  /api/admin/activities · POST /api/admin/activities`
  - `GET  /api/admin/awards · POST /api/admin/awards`
  - `POST /api/admin/awards/<lid>/cancel`
  - `GET  /api/admin/students`

### 미니게임 관리 (`games`) — `lib/src/screens/games_screen.dart`

- 상태: ✅ 완료 — 게임 표(서버 manifest 기준, ▲▼ 버튼으로 순서 → `games/order`), 사용 가능한 모듈로 추가(비활성 상태로), 켜기/끄기(검증 규칙 없는 모듈은 서버 거부 → 오류 창, 모듈 오류 표시), 보관/보관 해제, 테스트 플레이(단계별 `/play/<id>?preview=1&difficulty=lvN` 브라우저, 관리자 로그인 필요 안내), 모든/게임별 난이도 기본값 되돌리기
  - 게임 수정 창: 이름·힌트·설명·방법(LimitedTextField), 모듈 교체(게임 ID 유지, 확인 창), 보상(별 1/2/3 코인·하루 보상 제한·최소 별), 운영(동시 접속·지도 위치), 단계별 설정 lv1~lv6 표(settings_schema, 빈칸 = 모듈 기본값, 힌트 = 실제 값), 그림 카드 편집(최대 4장, 아이콘·동작·한국어/ru/zh, 기본값 되돌리기 = `howto_cards: null`)
  - **아이콘 (v4.0)**: 이모지 직접 입력 대신 학생 웹 이모지 아틀라스(`apps/student_web/assets/emoji/emoji_index.json` + `emoji_atlas.webp`)에서 고르기 — 파일을 복사하지 않고 실행 시 찾아 읽는다(`widgets/emoji_atlas.dart`, 없으면 서버 `/assets/assets/emoji/…`). 값은 그대로 `games.icon_emoji`. 또는 그림 올리기 `POST games/<gid>/image/icon`(PNG/JPG/WebP 5MB, `remove=1` 삭제) → `games.icon_file`/`icon_url`. 학생 웹 지도는 `icon_url` 을 그림으로 보여 준다(게임 상세 제목줄은 이모지만).
  - 공용 위젯 새 파일: `widgets/emoji_atlas.dart`(EmojiIndex·AtlasEmoji·showEmojiPicker·EmojiPickButton), `widgets/image_pick.dart`(checkImageUpload·pickCheckedImage — FilePickers 로 고르고 형식·크기 확인)
- legacy 원본:
  - `legacy_python/static/admin/admin.js  games()`
  - `legacy_python/app/games_registry.py · levels.py`
- API:
  - `GET  /api/admin/games · GET /api/admin/modules`
  - `POST /api/admin/games (추가) · POST /api/admin/games/<gid> (수정, need_confirm → postConfirm)`
  - `POST /api/admin/games/<gid>/state {active|archived}`
  - `POST /api/admin/games/<gid>/image/<kind> (multipart, ImageUploadButton)`
  - `POST /api/admin/games/<gid>/reset_settings · /api/admin/games/reset_all_settings`
  - `POST /api/admin/games/order {ids}`

### NFC 태그 관리 (`tags`) — `lib/src/screens/tags_screen.dart`

- 상태: ✅ 완료 — 태그 표(이름·설치 장소·연결 게임/종류 GAME·REAL·JOIN·SHOP·활성·NFC 기록용 URL·QR·기록 확인됨(v3.8: ✅/⚠️ 재기록 필요/미확인 + 시각·주소)·통계) + 추가·저장(need_confirm → 확인 창), 토큰 필수(주소에 토큰 없으면 확인 창)·토큰 다시 만들기, 재기록 필요만 보기, URL CSV 저장·전체 URL 복사
  - 태그 등록 도우미(3초 새로 고침): 시작/새 토큰/중지, 토큰 QR, 진행 상황, 설치 장소 프리셋, 순서표(+번호 스티커)·번호 스티커만 PDF 인쇄, 업체 주문용 CSV
  - 숨은 보물: 랭킹 포함 설정, 보물 추가·수정 표, 보물 카드 PDF 인쇄. 인쇄는 `printPdf`(tagCards·joinCard·treasureList·tagOrderSheet·numberStickers), HTML 은 [브라우저로 열기] 작은 버튼
- legacy 원본:
  - `legacy_python/static/admin/admin.js  tags()`
  - `legacy_python/static/admin/admin_tagsetup.js (휴대폰 한 대로 태그 등록, v3.8)`
  - `legacy_python/static/admin/admin_treasure.js  tagsPanel() (숨은 보물)`
  - `legacy_python/docs/NFC_태그_기록_방법_설명서.md`
- API:
  - `GET  /api/admin/tags · POST /api/admin/tags · /api/admin/tags/new · /api/admin/tags/<code>`
  - `GET  /api/admin/tags/<code>/qr.png[?download=1] · /api/admin/tags/urls.csv`
  - `GET  /admin/print/tags[?kind=treasure]`
  - `GET  /api/admin/tag_setup/status · /api/admin/tag_setup/qr.png`
  - `POST /api/admin/tag_setup/new · /presets · /stop`
  - `GET  /admin/print/tag_order · /api/admin/tags/order.csv`
  - `GET  /api/admin/treasures · POST /api/admin/treasures · /api/admin/treasures/<code> · /api/admin/treasures/settings`

### 상품 (`products`) — `lib/src/screens/products_screen.dart`

- 상태: ✅ 완료 — 상품 표(사진·상품명·교환 가격·실제/예약 재고·신청 가능·승인 누계·1인 제한·협찬) + 등록·수정 창(이름 30자·가격·재고·학생별 제한·표시 순서·설명 200자·협찬사 연결·"OO 협찬" 표시), 사진 PNG/JPG/WebP 5MB(SVG·초과는 업로드 전에 막음, 사진 삭제 `remove_image=1`), 활성/비활성. 저장은 multipart 한 번
- legacy 원본:
  - `legacy_python/static/admin/admin.js  products()`
- API:
  - `GET  /api/admin/products · POST /api/admin/products · POST /api/admin/products/<pid> (multipart 사진 포함)`

### 협찬·홍보 관리 (`promo`) — `lib/src/screens/promo_screen.dart`

- 상태: ✅ 완료 — ■ 전체 홍보 일괄 끄기(확인 창)/다시 켜기, 설정 전체 내보내기 zip(저장 창)·가져오기 zip(확인 창, 기존 협찬사는 보관), 기본 표시 방식 + 행사 기본 정보 7칸(글자 수 = 서버 `limits`) + 주최·주관·학원 로고 업로드/삭제 + 노출 통계 집계 켜기, 협찬사 표(⠿ 끌어서 순서 → `sponsors/order`, 밝은/어두운 배경 로고, 등급, 노출 위치, 기간, 활성/기간 외 표시, 켜기·끄기·수정·복제·보관, 보관된 협찬사 + 보관 해제), 추가·수정 창(이름·대체 텍스트·짧은/긴 문구·메모·웹사이트, 등급, 이름도 표시, 활성화, 노출 위치 여러 개, 기간 날짜+시각, 연결 상품, 로고 PNG/JPG/WebP 5MB 고르기 → 저장 후 업로드, 로고 삭제), 협찬 등급(이름·숨김·새 등급), 노출 위치(슬롯) 표(표시·최대·한 번에·순환 초), 폭별 미리보기(📱 휴대폰 화면 미리보기로 `promo_preview.html` 을 320·375·430px 로 브라우저에서 + 앱 안 슬롯별 '지금 보이는 내용' 요약 `/api/admin/promo/preview`) + 인쇄물 미리보기, 변경 이력 40개·이 시점으로 되돌리기(확인 창), 노출 통계 표·CSV 저장. 협찬 콘텐츠는 코드에 없음(모두 서버 데이터).
- 파일 창·브라우저는 `widgets/file_pickers.dart` 의 `filePickersProvider` 로 부른다(테스트에서 바꿔 끼움).
- legacy 원본:
  - `legacy_python/static/admin/admin.js  promoTab()`
  - `legacy_python/static/admin/promo_preview.html`
  - `legacy_python/docs/협찬_홍보_관리_설명서.md · 협찬사_로고_제출_규격_안내.md`
- API:
  - `GET  /api/admin/promo · POST /api/admin/promo/settings · /api/admin/promo/settings/logo/<which>`
  - `POST /api/admin/promo/sponsors · /api/admin/promo/sponsors/<sid> · /<sid>/logo · /<sid>/duplicate · /api/admin/promo/sponsors/order`
  - `POST /api/admin/promo/tiers · /api/admin/promo/slots/<key>`
  - `GET  /api/admin/promo/history · POST /api/admin/promo/history/<hid>/restore`
  - `GET  /api/admin/promo/stats · /api/admin/promo/stats.csv · /api/admin/promo/preview`
  - `GET  /api/admin/promo/export.zip · POST /api/admin/promo/import`
  - `POST /api/admin/phone_preview/ticket {path}` → 브라우저 `/admin/phone_preview?ticket=…&path=/static/admin/promo_preview.html`

### 행사 종료·시상·결과 (`event`) — `lib/src/screens/event_results_screen.dart`

- 상태: ✅ 완료 — 행사 상태·[행사 종료](확인 창)·다시 진행·교환 신청 마감/재개, 최종 순위 확정 표시·다시 계산, 시상 다음 공개/처음부터/진행 표, 시상 명단 인쇄, 결과 Excel·백업 zip·학년대 CSV/xlsx 저장, 보상 유예, 인증서 문구·대상·인쇄
- legacy 원본:
  - `legacy_python/static/admin/admin_event.js`
  - `legacy_python/app/event_state.py · final_results.py`
- API:
  - `GET  /api/admin/final (5초) · GET /api/admin/dashboard (미수령 수)`
  - `POST /api/admin/event {action: end|resume|close_shop|open_shop|grace}`
  - `POST /api/admin/final/recalc · /api/admin/awards/next · /api/admin/awards/reset`
  - `POST /api/admin/final/certificate`
  - `GET  /api/admin/final/export.xlsx · /api/admin/final/backup.zip · /api/admin/rank_groups/export.csv|xlsx (저장 창)`
  - `GET  /admin/print/awards · /admin/print/certificates?band=|names=&done_only=1 (인쇄 페이지)`
  - `브라우저: /board?mode=awards`

### 네트워크 설정 (`network`) — `lib/src/screens/network_settings_screen.dart`

- 상태: ✅ 완료 — 학생 접속 주소(복사)·LAN IPv4·IP 선택/직접 입력·포트 저장(태그 재기록 경고 확인 창)+[그 포트로 서버 다시 시작], Wi-Fi 체크리스트(Windows·macOS 방화벽), Wi-Fi QR·포스터 인쇄, 원격 관리 정책 안내+선생님 휴대폰 QR, 관리자 비밀번호 변경, 지금 DB 백업, 데이터 폴더 열기
- legacy 원본:
  - `legacy_python/static/admin/admin.js  settings() (서버 주소·Wi-Fi·비밀번호·백업 부분)`
  - `legacy_python/app/netinfo.py · security.py`
  - `legacy_python/docs/학원_WiFi_설정_설명서.md`
- API:
  - `GET  /api/admin/settings · GET /api/admin/network`
  - `POST /api/admin/settings {host_ip_override, port} · {wifi_ssid, wifi_password, wifi_security, wifi_hidden}`
  - `GET  /api/admin/wifi_qr.png · /admin/print/wifi (인쇄 페이지) · /api/admin/teacher_qr.png`
  - `POST /api/admin/password {old, new} · POST /api/admin/backup`

### 운영 설정 (`operation`) — `lib/src/screens/operation_settings_screen.dart`

- 상태: ✅ 완료 — 운영 모드·보상(투어/자유/지정 순서, 전체 완료 보너스, 최대 일시정지, 랭킹 표시 인원, QR 대체 접속, 태그 URL 토큰, 현장 회원가입, 학생 랭킹 공개, 코인 대결·최대 베팅·연타 시간 — legacy 와 같은 키 묶음으로 저장), 🔑 학생 로그인·가입 방식(로그인 QR 사용·현장 회원가입 허용 스위치 = 바로 저장, 실패하면 되돌림 + 현장 가입 QR + 입장 안내 포스터 인쇄), 📶 학원 Wi-Fi 연결 QR(`panels/wifi_qr_panel.dart`, 관리자 화면에만), 👥 미션 혼잡도 기준(붐빔 > 여유 검사), ⏱ 행사 종료 후 보상 유예(grace_sec), 📱 휴대폰 화면 미리보기(첫 화면·미션 지도·회원가입), 원격 관리 안내([네트워크 설정]으로 이동). legacy 에 원격 관리를 끄는 설정은 없어 안내만 둔다(README 원격 관리 정책).
- 📱 **휴대폰 화면 미리보기 (v4.0 5-3)** — `panels/phone_preview_panel.dart`: 데스크톱 3종(Windows·macOS·Linux)에서 함께 쓸 수 있는 앱 안 WebView 가 없다(webview_flutter = Windows·Linux 미지원, desktop_webview_window = 별도 창 + Linux WebKitGTK 개발 패키지 필요, 오프라인 설치본에 네이티브 의존성 추가). 그래서 내장 서버의 관리자 전용 페이지 `/admin/phone_preview`(packages/server `phone_preview.dart`)를 **기본 브라우저**로 연다: 실제 학생 화면을 같은 출처 iframe 320·375·430px 로 나란히, 위쪽 버튼으로 로그인·회원가입·미션 지도·상점·랭킹·내 정보·연결 테스트·홍보 슬롯 전환, 세 화면 새로고침. 외부 파일 없음(CSP nonce). 브라우저에는 앱의 관리자 쿠키가 없으므로 앱이 `POST /api/admin/phone_preview/ticket` 으로 30분짜리 표를 받아 주소에 붙인다(표는 이 페이지만 열고 관리자 권한은 주지 않음, 표 없고 관리자 로그인도 아니면 `/admin` 으로).
- legacy 원본:
  - `legacy_python/static/admin/admin.js  settings() — 운영 모드·보상, 혼잡도 기준`
  - `legacy_python/static/admin/admin_roster.js  roster-settings-slot (🔑 학생 로그인·가입 방식)`
- API:
  - `GET  /api/admin/settings · POST /api/admin/settings {mode, qr_enabled, tag_token_in_url, all_complete_bonus, max_pause_sec, allow_signup, show_ranking_to_students, ranking_size, duel_enabled, duel_max_bet, duel_tap_seconds, crowd_free_max, crowd_busy_min, …}`
  - `GET  /api/admin/join_qr.png · /api/admin/wifi_qr.png · /admin/print/wifi (입장 안내 포스터)`
  - `POST /api/admin/settings {login_qr_enabled} · {allow_signup} (스위치) · {wifi_ssid, wifi_password, wifi_security, wifi_hidden}`
  - `GET  /api/admin/final (grace_sec) · POST /api/admin/event {action: grace, grace_sec}`
  - `POST /api/admin/phone_preview/ticket {path}` → 브라우저 `/admin/phone_preview?ticket=…&path=…`

### 학년·단계 (`levels`) — `lib/src/screens/levels_screen.dart`

- 상태: ✅ 완료 — 단계 이름(20자)·연결 학년 칩(다른 단계에서 자동으로 옮김, 연결 안 된 학년 빨간 안내), 쉽게/어렵게 선택 허용 + 코인 %, 6단계 옮기기 결과 표시. 단계 키·학년 목록은 서버 응답에서
- legacy 원본:
  - `legacy_python/static/admin/admin.js  levelsPanel()`
  - `legacy_python/app/levels.py`
- API:
  - `GET  /api/admin/levels · POST /api/admin/levels {levels}`
  - `POST /api/admin/settings {level_down_coin_pct, level_up_coin_pct, allow_level_shift}`

### 랭킹 학년대 (`rank_groups`) — `lib/src/screens/rank_groups_screen.dart`

- 상태: ✅ 완료 — 학년대 표(이름 20자·연결 학년 체크, 한 학년은 한 학년대에만 — 다른 학년대에서 자동으로 빠짐, 삭제, + 학년대 추가), 어느 학년대에도 없는 학년 안내, 교실 화면(/board) 표시 방식(서버 `board_modes`), 학년대 저장(서버가 준 key 반영), 학년대별 최종 순위 CSV·엑셀 저장, 🏆 학년대별 랭킹 현황 표. 학년대 이름·학년 목록은 모두 서버 응답에서(CLAUDE.md 14)
- legacy 원본:
  - `legacy_python/static/admin/admin_rank.js  settingsPanel()`
  - `legacy_python/app/rank_groups.py`
- API:
  - `GET  /api/admin/rank_groups · POST /api/admin/rank_groups {groups, board_mode}`
  - `GET  /api/admin/rank_groups/stats · /api/admin/rank_groups/export.csv|xlsx (저장 창)`

### 도움말 번역 (`help_texts`) — `lib/src/screens/help_texts_screen.dart`

- 상태: ✅ 완료 — 🌐 도움말 번역(Русский · 中文): 원어민 검수 필요 경고, 항목마다 한국어/Русский/中文 칸 나란히(좁으면 세로), 각 칸 서버 `max`(200)자 제한 + 남은 글자, 비어 있으면 '학생에게 한국어로 보임' 안내, 관리자 수정값 표시 + [이 항목 기본 번역으로](확인 창), [도움말 번역 저장], [기본 번역으로 되돌리기](확인 창). 언어 목록·문구는 서버(`langs`, `items`)에서
- legacy 원본:
  - `legacy_python/static/admin/admin_help.js`
  - `legacy_python/app/help_i18n.py`
  - `legacy_python/docs/도움말_번역_관리_설명서.md`
- API:
  - `GET  /api/admin/help_texts · POST /api/admin/help_texts {items: {key: {ko, ru, zh}}} | {reset: true, key?}`

### 테스트 (미니게임·태그·상품·학년)

- 위젯: `test/catalog_screens_test.dart` (가짜 백엔드 `CatalogBackend`, 파일 창은 `filePickersProvider` 를 `TestPickers` 로 바꿈)
- 통합: `integration_test/catalog_flows_test.dart` — 실제 내장 서버로 게임 켜기(검증 없는 모듈 거부 포함)·아이콘/그림 카드 수정, 태그 추가+도우미 토큰, 사진 올려 상품 등록, 학년 연결 바꾸기. 화면 `screenshots/20_games … 28_levels.png`
