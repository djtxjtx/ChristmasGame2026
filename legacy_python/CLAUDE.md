# CLAUDE.md — 크리스마스 마법 대모험 2026 (NFC 스마트폰 미션 게임 v3)

이 파일은 이 저장소에서 작업하는 개발자·AI 도우미를 위한 개발 규칙이다. **아래 규칙은 모든 변경에 우선한다.**

## 시스템 개요
- 교사용 Windows 컴퓨터 1대가 `ChristmasGame.exe`(Python + Flask + waitress + SQLite)로 서버를 띄운다.
- 학생은 **자기 스마트폰 브라우저**로 접속한다(앱 설치 없음, Android·iPhone). PC·키보드·마우스 조작은 학생용으로 쓰지 않는다.
- 학원 곳곳의 NFC 태그(NTAG215 권장, NDEF URI 레코드)에는 `http://서버IP:포트/t/태그코드` 만 기록된다. Web NFC API 는 사용하지 않는다(학생 화면 포함). **예외(v4.6.5)**: NFC 등록 담당 선생님 화면(`/staff`, `static/staff/staff_nfc.js`)만 태그 쓰기·다시 읽기 확인에 Web NFC(`NDEFReader`)를 쓸 수 있다 — 쓰는 내용은 위 주소 하나뿐이고, 다시 읽은 주소가 서버의 태그 주소와 같을 때만 확인 완료로 기록한다. 지원하지 않는 휴대폰은 앱 방식(NFC Tools + 찍어서 확인)으로 동작한다.
- 두 가지 방식으로 동작한다. ① **학원 PC 방식**(기본): 외부 인터넷 없이 학원 내부 Wi-Fi 에서 `ChristmasGame.exe` 로. ② **인터넷 사이트 방식**(v4.7.0, `app/cloud.py`): `CG_CLOUD=1` + `PUBLIC_URL` 일 때 Firebase Hosting → Google Cloud Run 에서 창 없이 실행(`Dockerfile`, `cloud/`, `.github/workflows/deploy-cloud.yml`, 설명서 `docs/인터넷_사이트_배포_설명서.md`). 두 방식 모두 유지해야 하며 클라우드 전용 동작은 `cloud.is_cloud()` 로만 갈라서 학원 PC 방식은 그대로 둔다. 어느 방식이든 외부 CDN·폰트·이미지 URL 을 쓰지 않는다.
- **인터넷 사이트 방식 규칙**: ① Firebase Hosting 은 `__session` 쿠키 하나만 서버로 넘기므로 앱 쿠키는 모두 `cloud.CookiePacker` 가 `__session` 하나에 담는다 — 새 쿠키를 만들 때 이름이 `__session` 이면 안 되고, 쿠키 크기를 작게 유지한다. ② SQLite + Litestream 이라 Cloud Run 서버는 **반드시 1대**(`max-instances=1`)만 띄운다(2대 이상이면 기록이 갈라진다). ③ 태그·QR·카드 주소는 모두 `netinfo.base_url()`(= `PUBLIC_URL`)을 쓴다. ④ 관리자 첫 비밀번호는 Secret Manager(`ADMIN_INITIAL_PASSWORD`)에서만 오고 방문자가 첫 설정을 할 수 없다. 비밀 값은 저장소·환경변수 파일에 넣지 않는다. ⑤ (v4.8.3) "학원 Wi-Fi 에서만" 검사는 `netinfo.venue_ok`, 태그를 찍은 주소는 `netinfo.seen_host` 로만 판단한다. 인터넷 사이트에서는 아무 Wi-Fi·모바일 데이터로 되어야 하므로 화면에 학원 Wi-Fi 연결을 요구하는 문구를 새로 넣지 않는다(`<html data-cloud="on">`, `XC.cloud`).

## 폴더 구조
```
app/                 서버 (config, db, bootstrap, server, admin_api, play, shop, promo, games_registry, netinfo, security, main,
                     levels, rank_groups, help_i18n, roster, crowd, pickup, event_state, final_results, supervisor,
                     treasure, announce, helpreq, tag_setup, stations, station_api, station_board, student_notices, shopflag,
                     market, market_api, market_voice, hangul, coinadj, placement, notice_feed, easy_admin,
                     practice, santa, rehearsal_api, staff, staff_api, nfc_staff, cloud, errlog, teacher_missions)
app/seed/            최초 1회만 쓰는 초기 구성안(JSON). 코드에는 게임 목록이 없다.
games/<모듈>/        미니게임 모듈 (manifest.json + game.js + game.css + assets/). _template = 샘플 게임 템플릿
static/student/      학생용 모바일 사이트 (common.js, framework.js = 공통 게임 프레임워크)
static/admin/        교사용 관리자 사이트
static/market/       산타 마켓 학생용 키오스크(/kiosk)·선생님용 키오스크(/santa-market). 모양은 static/common/pixel/market_pixel.css, 관리자에서 바로 열기는 static/admin/kiosk_panel.js
static/teacher/      선생님 휴대폰 호출판(/teacher)
static/staff/        담당 선생님 휴대폰 화면(/staff) — 현장 게임 결과 입력·산타 마켓 포인트 주기·빼기·NFC 태그 등록(staff_nfc.js), 게임별 관리자 화면(/manage, manage.js — /staff 안에서도 같은 화면)
static/common/       여러 화면이 함께 쓰는 스크립트(rehearsal.js 리허설 띠, pointname.js 포인트 이름)
tools/               harness.html(게임 단독 실행), loadtest.py, build_windows.bat
tests/               pytest
docs/                한국어·중국어 설명서
cloud/               인터넷 사이트 방식(v4.7.0) 시작 스크립트·Litestream 설정·Hosting 정적 파일
데이터 폴더           %LOCALAPPDATA%\ChristmasGame2026 (DB, 업로드 로고·상품 사진, 백업) — 프로그램 폴더와 분리
```

## 개발 규칙 (필수)
1. **협찬·홍보 콘텐츠 하드코딩 금지.** 협찬사 이름·로고·홍보 문구·등급 명칭·주최/주관 표시·학원 로고를 소스코드·HTML·CSS·게임 이미지·인쇄 템플릿에 넣지 않는다. 모두 DB(`sponsors`, `sponsor_tiers`, `promo_slots`, `settings`) + 데이터 폴더 `uploads/promo` 에서 온다. 화면에는 `.promo-slot[data-slot]` 고정 크기 슬롯만 두고 `XC.loadPromo()` 가 채운다. 게임 플레이(조작) 영역에는 홍보를 넣지 않는다.
2. **게임 개수·게임 이름·게임 목록 하드코딩 금지.** "게임은 10개" 같은 숫자, 게임 이름, 게임별 보상 값을 공통 코드에 쓰지 않는다. 미션 수·완료율은 `games` 테이블의 활성(보관 안 됨) 게임으로 매번 계산한다(`play.progress`).
3. **게임 기록은 게임 고유 ID(`games.id`) 기준으로 저장**한다. 표시 이름·모듈이 바뀌어도 ID 는 바꾸지 않는다. 비활성·보관 게임의 별·코인·완료 기록은 지우거나 회수하지 않는다.
4. **새 게임은 템플릿과 공통 인터페이스를 따라 추가하고 공통 코드를 수정하지 않는다.** `games/_template` 을 복사 → `manifest.json` 의 `module` 을 폴더 이름으로 → `game.js` 에서 `XmasGame.define(ctx => ({load,start,pause,resume,end,submit,destroy}))`. 로그인·코인·세션·중복 제출·백그라운드 처리·결과 화면은 프레임워크가 한다. 공통 코드를 고쳐야만 한다면 구조가 잘못된 것이니 프레임워크를 일반화하라.
5. 결과 검증 규칙(`manifest.validation`: max_score, min_duration_sec, max_duration_sec, max_score_per_sec)이 없는 모듈은 활성화할 수 없다(서버가 거부).
6. NFC 태그 URL 에는 태그 코드만 넣는다(게임 이름·모듈 경로·협찬 정보 금지). 태그→게임 연결은 DB 에서 바꾼다.
7. 학생 데이터(계정·기록·코인·상품·교환)를 자동으로 삭제하는 코드·마이그레이션을 만들지 않는다. 예외는 두 가지뿐: ① 관리자가 학생 이름을 직접 입력해 확인하는 "학생 계정 삭제"(삭제 직전 자동 백업, admin_log 기록). ② v4.5.0 "연습 기록 지우기"(`app/practice.py` `wipe`) — 리허설이 꺼진 상태에서 전문가 모드 관리자가 확인 문장 "연습 기록 지우기" 입력 + 관리자 비밀번호 재입력으로만 실행하고, 지우는 대상은 `is_practice=1` 인 기록과 연습 학생 계정(`students.is_practice=1`)뿐이다. 같은 트랜잭션에서 실행 직전 DB 전체 백업(`before_practice_reset`, 자동 정리 제외) → 삭제 → 재고 복구 → 실제 학생 합계 재계산 → 검증(실제 기록 불변·코인 내역 합계 일치, 실패하면 전체 취소) → admin_log `practice_reset`(실제 기록, 지우지 않음). 시간 경과·시작 시 자동 실행, 실제 기록(`is_practice=0`) 삭제는 금지. 스키마 변경은 `ADD COLUMN`/`CREATE IF NOT EXISTS` 만. 시작 시 자동 백업(`backups/`).
8. 상점: 신청 = 예약만, 교사 승인 시에만 실제 코인·재고 차감, 거절·수령 시 추가 차감 없음. 랭킹·최종 순위·시상은 모두 별 많은 순 → 별이 같으면 누적 획득 코인(`coins_earned`) 순(v4.10.7, 기준은 `rank_groups.students_by_rank`·`ranked` 한 곳). **자동 승인 기능을 만들지 않는다.** 일괄 승인도 신청 1건씩 각자 트랜잭션(`shop.approve`), 같은 건 두 번 승인해도 1회만 차감.
9. 사용자 입력 텍스트는 서버에서 일반 텍스트로 정리하고 화면에서는 `textContent` 로만 출력한다(`innerHTML` 금지). 업로드는 PNG/JPG/WebP 만(SVG 금지), 5MB 제한.
10. 학생 화면 Mobile First: 320~430px, 터치 48px, Pointer Events, 전체 사이트 확대 차단 금지, 게임 영역에서만 터치 기본 동작 제한, PC 키보드 안내 금지.
11. 실제 NFC 태그·실제 스마트폰으로 확인하지 않은 항목은 TEST_REPORT.md 에 "미검증"으로 적는다. 에뮬레이션을 실기 테스트라고 주장하지 않는다.

12. **학년·단계**: 대상은 초1~고3(12개 학년), 단계는 lv1~lv6(키 고정, 이름·학년 연결은 관리자 설정 `settings.levels`, 코드 `app/levels.py`). 게임 manifest 의 default_settings 는 lv1~lv6 모두 있어야 하고, 시간·속도·간격·도움 설정에는 settings_schema 의 `adjust`(time·speed·interval·assist)를 달아 보조(lv1 쉽게)·도전(lv6 어렵게) 모드가 적용되게 한다. lv1·보조 모드(`ctx.bigTouch`)에서는 터치 대상 64px 이상.
13. **행사 시간 제한 없음.** 행사 상태는 '진행 중'/'종료됨'(`app/event_state.py`)뿐이며, 선생님이 [행사 종료]를 누를 때만 종료된다. 시간 경과로 자동 종료·보상 중지·신청 마감을 만들지 않는다. 행사의 남은 시간·종료 예고를 화면에 넣지 않는다(v4.5.0 🎅 산타 출동 카운트다운은 관리자가 켠 이벤트 시간이라 예외). 최종 순위는 확정본(`final_results`)을 쓰고 [최종 순위 다시 계산] 때만 바뀐다.
14. **학년대(랭킹)·도움말 번역은 데이터**: 학년대는 `settings.rank_groups`, 도움말 번역은 `settings.help_texts` + manifest `howto_cards` 의 `text_ru`/`text_zh`. 코드에 학년대 이름·번역 문구를 고정하지 않는다. 학생 내보내기·인쇄물에는 이름·학년만(비밀번호·토큰 금지).

## 자주 쓰는 명령
```bash
python -m app.main --headless --port 8080     # 창 없이 서버
python -m pytest -q tests/test_api.py           # 백엔드 테스트 (빠름)
python -m pytest -q tests/ui_mobile_test.py     # 휴대폰 화면·게임 자동 완주 (Node+playwright 필요, 약 7분)
python -m http.server 8765                     # 후 tools/harness.html?module=<모듈> 로 게임 단독 실행
python tools/loadtest.py --base http://127.0.0.1:8080 --users 60 --admin-pw <비번>
tools\build_windows.bat                        # Windows 에서 ChristmasGame.exe 빌드
```
테스트용 서버는 `CG_DATA_DIR` 환경변수로 별도 데이터 폴더를 지정해 실제 행사 DB 를 건드리지 않는다.
