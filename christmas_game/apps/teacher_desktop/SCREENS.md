# 관리자 화면 목록 (apps/teacher_desktop)

메뉴 순서는 `lib/src/screens/admin_menu.dart`. 화면 1개 = `lib/src/screens/<이름>_screen.dart` 파일 1개. 상태: ✅ 완료, ⬜ placeholder(TODO).

| 메뉴 (key) | 파일 | 상태 |
|---|---|---|
| 대시보드 (`dash`) | `dashboard_screen.dart` | ✅ 완료 |
| 교환 승인 (`orders`) | `orders_screen.dart` | ⬜ TODO |
| 선물 수령 (`pickup`) | `pickup_screen.dart` | ⬜ TODO |
| 학생 (`students`) | `students_screen.dart` | ⬜ TODO |
| 코인·별 지급 (`awards`) | `awards_screen.dart` | ⬜ TODO |
| 미니게임 관리 (`games`) | `games_screen.dart` | ⬜ TODO |
| NFC 태그 관리 (`tags`) | `tags_screen.dart` | ⬜ TODO |
| 상품 (`products`) | `products_screen.dart` | ⬜ TODO |
| 협찬·홍보 관리 (`promo`) | `promo_screen.dart` | ⬜ TODO |
| 행사 종료·시상·결과 (`event`) | `event_results_screen.dart` | ✅ 완료 |
| 네트워크 설정 (`network`) | `network_settings_screen.dart` | ✅ 완료 |
| 운영 설정 (`operation`) | `operation_settings_screen.dart` | ⬜ TODO |
| 학년·단계 (`levels`) | `levels_screen.dart` | ⬜ TODO |
| 랭킹 학년대 (`rank_groups`) | `rank_groups_screen.dart` | ⬜ TODO |
| 도움말 번역 (`help_texts`) | `help_texts_screen.dart` | ⬜ TODO |

레거시 브라우저 관리자 화면(`/admin`)의 메뉴 9개(대시보드·교환 승인·학생·코인·별 지급·미니게임 관리·NFC 태그 관리·상품·협찬·홍보 관리·네트워크·설정)는 모두 위 목록에 있다. "네트워크·설정" 한 화면에 있던 것은 네트워크 설정 / 운영 설정 / 학년·단계 / 랭킹 학년대 / 도움말 번역으로 나눴고, 대시보드에 있던 행사 종료 패널은 [행사 종료·시상·결과] 화면에도 모았다. `/admin/pickup`(pickup.html)은 [선물 수령]. 선생님 휴대폰 화면 `/teacher` 는 휴대폰용이라 서버 웹 화면 그대로 둔다(원격 관리).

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
11. 다른 메뉴로 이동: `ref.read(adminNavProvider.notifier).go('students', {'search': 이름})` — 받는 화면은 `ref.read(adminNavProvider).arg` 를 읽는다.
12. CLAUDE.md 규칙 그대로: 협찬·게임 목록·학년대 이름 하드코딩 금지, 사용자 입력은 `Text` 로만(HTML 해석 없음), 자동 승인 금지, 학생 데이터 자동 삭제 금지, 행사 시간 제한·남은 시간 표시 금지.
13. 위젯 테스트는 `test/support/fakes.dart` 의 `FakeBackend.handle()` 에 자기 API 응답을 더하고 `fakeApp(b)` 로 띄운다.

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

- 상태: ⬜ TODO (placeholder) — 상태 필터(전체/승인 대기/승인됨(미수령)/수령 완료/거절/학생 취소) + 신청 표 / 승인·거절(사유 60자)·수령 완료 버튼 — 승인 때만 코인·재고 차감 안내 문구 그대로 / 일괄 선택 → 미리보기 → 승인/거절 (자동 승인 기능 금지, CLAUDE.md 8) / 미수령 선물 목록 + 인쇄 / 처리 후 adminBadgesProvider.pollOrders() 로 메뉴 배지 갱신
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

- 상태: ⬜ TODO (placeholder) — 5자리 수령 번호 입력 → 학생 이름·학년·선물 목록 표시(선생님이 얼굴 확인) / [수령 완료] (추가 차감 없음) / 웹캠 QR 읽기(legacy jsQR)는 데스크톱에서 선택 사항 — 카메라 플러그인 필요 시 README 에 적기 / 선생님 휴대폰용 /admin/pickup 웹 화면은 서버에 그대로 있음(원격 관리 정책)
- legacy 원본:
  - `legacy_python/static/admin/pickup.html · pickup.js · pickup.css`
  - `legacy_python/app/pickup.py`
- API:
  - `GET  /api/admin/pickup/lookup?code=<5자리>`
  - `POST /api/admin/pickup/complete {order_ids}`
  - `GET  /api/admin/pickup/unpicked`

### 학생 (`students`) — `lib/src/screens/students_screen.dart`

- 상태: ⬜ TODO (placeholder) — 이름 검색 + 학년대 필터 + 학생 표(이름·학년·단계·누적·보유·예약·별·미션 완료·최근 접속·비밀번호·상태) / 도움 요청에서 넘어올 때 ref.read(adminNavProvider).arg['search'] 를 검색칸에 넣기 / 학년 바꾸기(확인 창), 비밀번호 확인(localhost)·재설정, 잠금 해제, 사용 중지/재개 / 삭제: confirmDialog(typeToConfirm: 학생 이름) — 삭제 직전 서버가 자동 백업 (CLAUDE.md 7) / 내역·지급(ledger) 창 / 명단 등록(CSV/xlsx 양식 받기·미리보기·검증·등록·결과 파일 저장) + 로그인 카드 인쇄·재발급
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

- 상태: ⬜ TODO (placeholder) — ① 무엇을 줄까요? (현실 게임·활동 목록, 추가·수정) / ② 누구에게 줄까요? (여러 명 = 팀 지급, 학생 검색) / 지급 실행 + 최근 지급 기록 + 취소 / 코인 대결(/api/admin/duels)은 선생님 휴대폰(/teacher) 전용 — 데스크톱에는 목록만 선택
- legacy 원본:
  - `legacy_python/static/admin/admin.js  awardsTab(), showLedger()`
  - `legacy_python/app/awards.py`
- API:
  - `GET  /api/admin/activities · POST /api/admin/activities`
  - `GET  /api/admin/awards · POST /api/admin/awards`
  - `POST /api/admin/awards/<lid>/cancel`
  - `GET  /api/admin/students`

### 미니게임 관리 (`games`) — `lib/src/screens/games_screen.dart`

- 상태: ⬜ TODO (placeholder) — 게임 표(드래그로 순서), 활성/비활성/보관, 테스트 플레이 링크(/play/<id>?preview=1 브라우저) / 게임 수정: 이름·설명·방법·힌트·아이콘(글자 수 제한 LimitedTextField), 그림 설명 카드, 보상, 운영, 단계별 설정 lv1~lv6(빈칸 = 모듈 기본값) / 학생 기록에 영향 있는 변경은 ApiClient.postConfirm + confirmDialog / 게임 이름·개수를 코드에 쓰지 않는다(CLAUDE.md 2)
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

- 상태: ⬜ TODO (placeholder) — 태그 표(코드·이름·종류·연결 게임·토큰 필수·활성·접속 수) + 추가·수정 / 태그 URL 목록 CSV 저장, QR 이미지(AdminImage), 태그 인쇄 / 휴대폰으로 태그 등록하기(QR 표시·진행 상황·재기록 필요만 보기) / 숨은 보물 태그 설정(선착순·보너스 코인·랭킹 포함) / 태그 URL 에는 태그 코드만(CLAUDE.md 6)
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

- 상태: ⬜ TODO (placeholder) — 선물 상품 표(이름·가격·재고·예약·사진·활성) + 추가·수정 / 사진 업로드 PNG/JPG/WebP 5MB (ImageUploadButton / pickImageFile)
- legacy 원본:
  - `legacy_python/static/admin/admin.js  products()`
- API:
  - `GET  /api/admin/products · POST /api/admin/products · POST /api/admin/products/<pid> (multipart 사진 포함)`

### 협찬·홍보 관리 (`promo`) — `lib/src/screens/promo_screen.dart`

- 상태: ⬜ TODO (placeholder) — 기본 표시 방식·행사 기본 정보(학원 로고 업로드) / 협찬사 목록(드래그 순서, 복제, 로고, 노출 위치·기간, 연결 상품) / 협찬 등급(명칭·개수), 노출 위치(슬롯) 켜기/끄기 / 폭별 미리보기(promo_preview.html 을 브라우저로), 변경 이력·되돌리기, 노출 통계 CSV, 내보내기/가져오기 zip / 협찬 콘텐츠를 코드에 넣지 않는다(CLAUDE.md 1)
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

- 상태: ⬜ TODO (placeholder) — 운영 모드(투어/자유/지정 순서)·전체 완료 보너스·최대 일시정지·랭킹 표시 인원 / QR 대체 접속, 태그 URL 토큰, 현장 회원가입, 학생 랭킹 공개, 코인 대결(최대 베팅·연타 시간) / 👥 미션 혼잡도 기준(여유 ≤ / 붐빔 ≥, 붐빔 > 여유 검사) / 🔑 로그인 QR 사용·현장 가입 QR
- legacy 원본:
  - `legacy_python/static/admin/admin.js  settings() — 운영 모드·보상, 혼잡도 기준`
  - `legacy_python/static/admin/admin_roster.js  roster-settings-slot (🔑 학생 로그인·가입 방식)`
- API:
  - `GET  /api/admin/settings · POST /api/admin/settings {mode, qr_enabled, tag_token_in_url, all_complete_bonus, max_pause_sec, allow_signup, show_ranking_to_students, ranking_size, duel_enabled, duel_max_bet, duel_tap_seconds, crowd_free_max, crowd_busy_min, …}`
  - `GET  /api/admin/join_qr.png`

### 학년·단계 (`levels`) — `lib/src/screens/levels_screen.dart`

- 상태: ⬜ TODO (placeholder) — lv1~lv6 이름·연결 학년(각 학년은 한 단계에만) 표 / 쉽게/어렵게 선택 허용 + 코인 %  / 6단계 데이터 옮기기 결과 표시(migration) / 단계 키·학년 목록은 서버 응답에서(코드에 고정 금지, CLAUDE.md 12)
- legacy 원본:
  - `legacy_python/static/admin/admin.js  levelsPanel()`
  - `legacy_python/app/levels.py`
- API:
  - `GET  /api/admin/levels · POST /api/admin/levels {levels}`
  - `POST /api/admin/settings {level_down_coin_pct, level_up_coin_pct, allow_level_shift}`

### 랭킹 학년대 (`rank_groups`) — `lib/src/screens/rank_groups_screen.dart`

- 상태: ⬜ TODO (placeholder) — 학년대 이름·개수·학년 연결 편집 / 교실 화면(/board) 표시 방식 선택 / 학년대 이름을 코드에 고정하지 않는다(CLAUDE.md 14)
- legacy 원본:
  - `legacy_python/static/admin/admin_rank.js  settingsPanel()`
  - `legacy_python/app/rank_groups.py`
- API:
  - `GET  /api/admin/rank_groups · POST /api/admin/rank_groups {groups, board_mode}`
  - `GET  /api/admin/rank_groups/stats`

### 도움말 번역 (`help_texts`) — `lib/src/screens/help_texts_screen.dart`

- 상태: ⬜ TODO (placeholder) — 🌐 도움말 번역(Русский · 中文) 키별 편집 표 / 기본값 되돌리기·글자 수 제한
- legacy 원본:
  - `legacy_python/static/admin/admin_help.js`
  - `legacy_python/app/help_i18n.py`
  - `legacy_python/docs/도움말_번역_관리_설명서.md`
- API:
  - `GET  /api/admin/help_texts · POST /api/admin/help_texts`
