# 테스트 결과 보고서 (v3.0.0, 2026-11-30)

**개발 환경**: Linux 클라우드 컨테이너, Python 3.13, Chromium(Playwright) 모바일 에뮬레이션. **실제 NFC 태그·실제 스마트폰·Windows·실제 학원 Wi-Fi 는 사용할 수 없었습니다.** 아래에서 "통과"는 이 환경에서 자동 테스트로 확인한 것이고, "미검증"은 실제 기기·현장에서 확인해야 하는 항목입니다. 브라우저 에뮬레이션만으로 실제 NFC 인식 테스트를 완료했다고 보지 않습니다.

## 1. 자동 테스트 요약
| 종류 | 도구 | 결과 |
|---|---|---|
| 백엔드 API·규칙 | `pytest tests/` (21개) | **21/21 통과** |
| 모바일 E2E 흐름 | Playwright, 320·360·375·390·412·430px, 터치 에뮬레이션 | **통과** (6개 폭 모두, 페이지 오류 0) |
| 게임 모듈 단독 | `tools/harness.html` + Playwright (각 모듈 3개 난이도 × 320·412px, 일시정지/재개, 끝까지 플레이, 시간 초과 종료) | **10종 모두 통과** (결과 키·범위가 result_schema 와 일치, 점수가 검증 규칙 이내, destroy 후 DOM 잔여 없음) |
| 게임 모듈 실제 프레임워크 | `/play/<id>?preview=1`, 320·430px, 시작·무작위 터치·백그라운드 일시정지/재개 | **11개(10종+샘플) 통과** — 페이지 오류 0, 가로 넘침 0, 44px 미만 버튼 0 |
| 홍보 슬롯 레이아웃 | 가로·세로·정사각·투명 로고 + 최대 글자 수, 320px | **통과** (슬롯 높이 64px 고정, 가로 넘침 없음, 이미지 정상 로드) |
| 서버 부하(HTTP) | `tools/loadtest.py` 60명 동시 | **통과** (아래 4절) |

## 2. 필수 실제 테스트 항목 (16항)
| 항목 | 결과 | 근거 |
|---|---|---|
| Android 스마트폰 NFC URL 접속 | **미검증** | 실제 기기·태그 없음 |
| Samsung Galaxy NFC URL 접속 | **미검증** | 〃 |
| iPhone NFC URL 접속 | **미검증** | 〃 |
| iPhone Safari 게임 실행 | **미검증** | WebKit 실기 없음 (Chromium 에뮬레이션만) |
| Android Chrome 게임 실행 | 부분 통과 | Chromium 모바일 에뮬레이션 통과, 실기 미검증 |
| Samsung Internet 게임 실행 | **미검증** | |
| NFC 미지원 폰 QR코드 접속 | 부분 통과 | QR PNG 생성·URL 동일성 확인, 실제 카메라 인식 미검증 |
| NFC 접속 후 회원가입 | 통과(에뮬레이션) | `/t/코드` → 로그인 이동 → 가입 → 태그 재접속 → 게임 |
| NFC 접속 후 로그인 | 통과 | `test_tag_routing`, E2E |
| 로그인 후 원래 게임으로 이동 | 통과 | `next=/t/코드` 처리 |
| NFC 게임 간 세션 유지 | 통과 | 쿠키 세션 유지, 다른 게임 시작 시 이전 판 안전 종료(`test_pause_does_not_count_and_new_game_abandons_old`) |
| 활성화된 모든 게임 터치 조작 | 통과(에뮬레이션) | 하네스 + 실제 프레임워크 터치 이벤트 |
| 3개 난이도별 게임 실행 | 통과 | 하네스 3개 난이도, 관리자 미리보기 |
| 스마트폰 한글 입력 | **부분/미검증** | 조합(composition) 이벤트 흉내 테스트 통과. 실제 Gboard·삼성 키보드·iOS 키보드 미검증 |
| 화면 회전 | 부분 통과 | resize 대응·회전 안내 오버레이 구현, 실기 회전 미검증 |
| 화면 잠금 및 복귀 | 통과(흉내) | visibilitychange → 일시정지 → 계속하기, 서버 일시정지 시간 제외·한도 초과 무효(`test_pause_too_long_expires`) |
| 네트워크 끊김 및 복구 | 부분 통과 | 결과 localStorage 보관·재전송 로직 구현, 재전송 중복 방지 서버 테스트 통과. 실제 Wi-Fi 끊김 미검증 |
| 게임 결과 중복 제출 방지 | 통과 | `test_reward_and_duplicate_submit`, 부하 테스트 60/60 |
| 스마트폰 상품 교환 신청 | 통과 | `test_shop_reserve_approve_reject` |
| 교사 승인 전 실제 코인 유지 | 통과 | 예약만, 보유 코인 유지 |
| 교사 승인 후 실제 코인 차감 | 통과 | 승인 시 차감, 거절·수령 시 추가 차감 없음 |
| 실시간 랭킹 | 통과 | 누적 획득 코인 기준, 교환 후 감소 없음 |
| 실시간 교환 승인 알림 | 통과 | 지도·상점 폴링 알림 |
| 인터넷 차단 상태 내부 Wi-Fi 실행 | 부분 통과 | 외부 URL·CDN 참조 없음(코드 검사). 실제 무인터넷 공유기 미검증 |
| 50명 이상 동시 접속 부하 | 통과(서버 HTTP) | 4절. 무선 구간 미검증 |

## 3. 미니게임 교체·협찬 관련 테스트
| 항목 | 결과 | 테스트 |
|---|---|---|
| 템플릿으로 새 게임 추가 시 공통 코드 수정 없이 동작 | 통과 | `test_activation_requires_validation_rules` (템플릿 복사 → 추가 → 활성화 → 파일 제공) |
| 게임 1개 비활성화 시 미션 수·진행률·축하 조건 변경 | 통과 | `test_game_changes_keep_records`, `test_all_complete_and_bonus` |
| 게임 수 증감 시 지도 자동 배치 | 통과 | E2E(게임 수 기반 격자), 지정 위치 모드 구현 |
| 같은 태그에 다른 게임 연결, 재기록 없음 | 통과 | `test_tag_relink_without_rewrite` (URL 불변) |
| 비활성 태그 한국어 안내 | 통과 | `test_tag_routing` |
| 게임 이름 변경 후 기록 유지 | 통과 | `test_game_changes_keep_records` |
| 게임 보관 후 코인·랭킹 유지 | 통과 | 〃 |
| 행사 중 게임 교체 시 확인 창 | 통과 | need_confirm 응답 + 관리자 화면 confirm |
| 검증 규칙 없는 게임 활성화 차단 | 통과 | `test_activation_requires_validation_rules` |
| 관리자 테스트 플레이 미반영 | 통과 | `test_preview_not_recorded` |
| 협찬사 0개 상태 정상 표시 | 통과 | `test_promo_zero_sponsors_and_default_modes`, E2E |
| 기본 표시 방식 4종 전환 | 통과 | 〃 |
| 협찬사 추가 후 재시작 없이 반영 | 통과 | `test_sponsor_lifecycle` |
| 로고 교체 후 캐시 문제 없음 | 통과 | 로고 주소가 내용 해시로 바뀜 |
| 가로·세로·정사각·투명 로고 | 통과 | 1절 레이아웃 테스트 |
| 최대 글자 수 문구 320px | 통과 | 말줄임 처리, 넘침 없음 |
| SVG·용량 초과 업로드 거부 | 통과 | `test_sponsor_lifecycle` |
| HTML·스크립트 문구 → 일반 텍스트 | 통과 | 저장 원문 유지 + textContent 출력 |
| 노출 시작·종료 시간 | 통과 | 〃 |
| 전체 홍보 일괄 끄기 | 통과 | 〃 |
| 협찬사 비활성화 후 상품·교환 기록 유지 | 통과 | 〃 (보관 후 승인까지 확인) |
| 설정 내보내기 → 다른 컴퓨터 가져오기 | 통과 | `test_promo_history_export_import` (로고 파일 삭제 후 복원) |
| 프로그램 업데이트 후 협찬 설정·로고 유지 | 통과(설계) | 데이터 폴더 분리. Windows 재설치 실측 미검증 |
| 인쇄물 최신 협찬 반영 | 통과 | `test_print_page_uses_current_promo`; QR 실제 인식률 **미검증** |

## 4. 서버 부하 테스트 (HTTP, 같은 컴퓨터) — 무선 테스트와 구분
`python tools/loadtest.py --users 60 --play-sec 18` (가입 → 지도 → 게임 시작 → 18초 동안 상태 폴링 → 결과 제출 + 재전송 → 상점 → 교환 신청 → 랭킹, 관리자 대시보드 동시 폴링)
- 동시 사용자 **60명**, 요청 789건, **HTTP 200: 789건, 연결 오류 0건**
- 결과 제출 성공 60/60, 재전송 중복 처리 60/60 (이중 지급 0)
- 응답시간 중앙값 6ms, 95% 309ms, 최대 560ms (가입·게임 시작의 비밀번호 해시/쓰기 잠금이 가장 느림)
- **실제 Wi-Fi 무선 접속 테스트: 미검증** — 공유기·AP 성능에 따라 다르므로 행사장에서 30~60대 실기로 확인 필요.

## 5. 하드코딩 점검 결과
- 기존 프로젝트 파일이 이 환경에 없어 새로 구현했으므로 "기존 코드에 고정된 협찬사·게임 목록"은 **발견 대상 없음**.
- 새 코드 점검(`grep`): 공통 코드(app/, static/)에 게임 이름·게임 수·게임별 보상·협찬사 이름·로고 파일명 없음. 초기 게임 구성은 `app/seed/initial_setup.json`(최초 1회 DB 입력용)에만 있음.

## 6. 빌드
- `ChristmasGame.exe`: **생성됨(25MB, 단일 파일)** — Linux 에서 Wine 9.0 + Windows용 Python 3.11.9(NuGet 공식 패키지, Tcl/Tk 8.6.14 는 Anaconda 패키지에서 추가) + PyInstaller 6.22 로 빌드.
  - Wine 에서 실행 검증: GUI 창 표시·서버 자동 시작, `--headless` 모드, 모바일 E2E 흐름(6개 화면 폭) 통과, 게임 11개 스모크 테스트 통과, 로고 업로드·WebP 변환 통과.
  - **실제 Windows 10/11 실행은 미검증** — 행사 전 교사용 PC 에서 실행 확인 필요. 코드 서명이 없어 SmartScreen 경고가 뜰 수 있음("추가 정보 → 실행").
- `ChristmasGame2026_NFC_Mobile_KR.zip`: exe + 소스·문서·QR 포함 배포본(`tools/package.py --exe`).

## 7. 게임별 참고 (봇 플레이 기준, 아이들 대상 미검증)
- 별 기준값은 자동 봇 플레이로 추정한 값입니다. 행사 전 실제 학생 몇 명으로 시험해 관리자 화면에서 조정하세요.
- code_breaker·secret_room 은 완벽히 아는 봇이 초당 최대 점수 제한(100)에 근접했습니다. 정직한 학생은 훨씬 낮지만, 반복 플레이 숙련자는 제한에 가까워질 수 있습니다(보상 횟수 기본 1회).
- typing_magic·code_breaker 의 한글 입력은 조합 이벤트를 흉내 낸 테스트만 통과했습니다. 실제 Gboard·삼성 키보드·iOS 키보드에서 꼭 확인하세요.
- 실제 멀티터치는 CDP 합성 터치(santa_run 슬라이딩+점프 동시 입력)로만 확인했습니다.

## 8. v3.4.0 ("v3.1 변경 지시": 초등 난이도 완화 + 그림·움직이는 시범 설명) — 2026-12-10
실행: `python -m pytest -v tests/test_api.py tests/ui_mobile_test.py` → **41개 모두 통과**(약 7분). UI 테스트는 실제 서버 + Chromium 모바일 에뮬레이션(터치)입니다.

| 항목 | 결과 | 근거 |
|---|---|---|
| 게임 10종 소개 화면에 그림 카드 표시(2~4장, 문구 14자 이내) | 통과 | `test_intro_screens` |
| 320px(320×568)에서 스크롤 없이 시작 버튼 보임, 가로 넘침 없음 | 통과 | 〃 (11개 게임 전부) |
| 손가락 시범 애니메이션 표시 | 통과 | 〃 (CSS animation 동작 확인) |
| 시작 직후 2.5초 시범 표시 후 사라짐, 시범 중 터치 전달 | 통과 | 〃 + 별도 확인(시범 중 탭 → 점수 증가) |
| 음성 미지원 시 [설명 듣기] 숨김 / 지원 시 표시 | 통과 | 〃 (speechSynthesis 제거한 페이지로 확인) |
| 관리자 카드 수정 → 학생 화면 반영, [기본값으로] | 통과 | 〃 + `test_howto_cards_admin_edit_and_reset` |
| 설명 영상 자리(파일 있을 때만 표시) | 통과 | `test_howto_video_slot` |
| 타자 마법 blocks 모드 완주(키보드 입력창 없음, 틀리면 흔들림) | 통과 | 봇 checks |
| 암호 해독 저학년 키보드 입력 없이 완주 | 통과 | 봇 checks(no_keyboard_used) |
| 비밀 방 guide 반짝임 | 통과 | 봇 checks(19단계 모두 반짝임 일치) |
| 보석 팡 5초 무조작 힌트 깜빡임 | 통과 | 봇 checks |
| 다른 그림 찾기 20초 후 힌트 버튼, 1초 반짝임, −30점 | 통과 | 봇 checks |
| 저학년 설정 10종 정상 완주 → 별 1개 이상, 결과 검증 통과 | 통과 | `test_elem_low_bot_completes_with_star` ×10 (320px) |
| [모든 게임 새 기본값 적용] 후 기존 코인·별·랭킹 유지 | 통과 | `test_reset_difficulty_defaults_keeps_coins` |
| 저학년 버튼·터치 대상 56px 이상 | 부분 통과 | 9종 측정 통과. **보석 팡 6×6 판은 320px 에서 칸 53px**(6×56=336px > 화면) |
| 고학년·중학생 설정 봇 플레이 결과가 검증에 걸리지 않음 | 통과 | 게임별 1회씩(에이전트 실행) |

**미검증**: 실제 초등학생 체험(별 기준이 아이들에게 맞는지), 실제 스마트폰(삼성·아이폰)에서의 손가락 애니메이션·음성 읽기(기기별 한국어 음성 유무), 실제 한글 키보드, 설명 영상 실제 파일 재생. 봇은 "보통 아이"를 흉내 낸 자동 플레이이며 실제 아이의 데이터가 아닙니다.

## 9. v3.5.0 ("v3.2": 초1~고3, 6단계) · v3.6.0 ("v3.3": GAME10 → 루돌프의 종소리 기억하기) — 2026-12-10
실행: `python -m pytest -v tests/test_api.py tests/ui_mobile_test.py` → **54개 모두 통과**(API 37 + 휴대폰 화면 17, 약 13분). 화면 테스트는 실제 서버 + Chromium 모바일 에뮬레이션입니다.

### v3.2 (6단계)
| 항목 | 결과 | 근거 |
|---|---|---|
| 학년 12개(초1~고3), 회원가입 큰 버튼 3줄, 선택 상자 없음 | 통과 | `test_levels_grades_and_shift`, `test_intro_screens`(join) |
| 학년→단계 연결(초3→lv2, 초5→lv3, 중2→lv4, 중3→lv5 …), 관리자 변경·중복/누락 거부 | 통과 | `test_levels_grades_and_shift` |
| 한 단계 쉽게/어렵게, lv1 보조 모드(시간 +30%, 코인 80%), lv6 도전 모드 | 통과 | 〃, `test_apply_mode_adjust` |
| lv1 손가락 시범 4초, 그 외 2.5초 | 통과 | `test_intro_screens` |
| 기존 데이터 옮기기(low→lv1·high→lv3·middle→lv4, 확인 필요 학생 lv6, 백업, 1회, 기록·코인 유지) | 통과 | `test_migrate_old_levels` |
| 게임 10종 lv1 정상 완주 → **별 2개 이상**·결과 검증 통과 | 통과 | `test_lv1_bot_completes_with_star` ×10 (320px) |
| 게임 10종 lv2~lv6·lv1 보조·lv6 도전 모드 봇 결과가 검증에 걸리지 않음 | 통과 | 게임 에이전트 실행(게임당 8회 이상) + 규칙 계산 검사 72경우(모듈 4종) |
| lv1·보조 모드 터치 대상 64px 이상 | 부분 통과 | **보석 팡 6×6 판은 320px 에서 칸 53px**(6×64=384px > 화면). 그 외 측정 통과 |
| 고학년 단계(lv3~lv6) 터치 대상 48px 이상 | 부분 통과 | 보석 팡 7×7·8×8 판은 320px 에서 40~45px |

### v3.3 (GAME10 교체)
| 항목 | 결과 | 근거 |
|---|---|---|
| 새로 설치: GAME10 → 종소리 게임, 비밀 방 seed 제외, 미션 10개 | 통과 | `test_fresh_install_game10_is_bell` |
| 기존 설치: 자동 1회(백업) → 새 게임 추가·켬, GAME10 재연결, 비밀 방 보관, 코인·별·랭킹·완료 기록 유지 | 통과 | `test_existing_install_swaps_game10` |
| 관리자가 GAME10 을 다른 게임에 연결해 둔 경우 자동 변경 없이 "GAME10 교체 필요" 알림 | 통과 | `test_existing_install_admin_relinked_game10_only_notice` |
| GAME10 태그로 접속 시 새 게임 열림 | 통과 | 위 두 테스트 |
| 종소리 lv1~lv6·보조·도전 정상 기록 검증 통과(빠른 기록 포함), 불가능한 기록 거부 | 통과 | `test_bell_validation_all_levels_and_modes`(54경우) |
| 종소리 각 단계 완주(별 2개 이상) + 보여주는 동안 터치 무시 + 틀리면 목숨 −1·같은 라운드 다시 + 일시정지 후 라운드 다시 + 소리 끈 상태 플레이 + lv1 정답 종 반짝임 | 통과 | `test_lv1_bot…[bell_memory]`, `test_bell_memory_levels` lv2~lv6, `test_bell_memory_lv6_challenge` |
| 공통 코드 수정 없음 | **해당 없음(변경 있음, 보고)** | git 저장소가 아니어서 파일 지문(SHA-256) 비교로 확인. 게임 추가 자체는 공통 코드 수정 없음. 단, 설치된 DB 자동 교체를 위해 데이터 교체 실행기(`app/data_migrations.py`)·호출(`app/bootstrap.py`)·관리자 알림(`app/admin_api.py`, `static/admin/admin.js`·`admin.html`)을 추가함 |

**미검증**: 실제 스마트폰(삼성·아이폰)에서의 종소리 소리·진동·반짝임, 실제 학년별 학생 체험(별 기준은 봇·계산·모의 실험으로 정함), 실제 한글 키보드, 실제 NFC 태그로 GAME10 접속.

## 명단 사전 등록 · 로그인 카드 · 바로 로그인 QR · 입장 안내 포스터 (v3.5 "명단/카드") — 2026-12-10
| 항목 | 결과 | 근거 |
|---|---|---|
| 명단 업로드(xlsx·CSV UTF-8/UTF-8-BOM/CP949) → 미리보기만(등록 안 함), 이름·학년·비밀번호 오류, 파일 안 중복, 이미 등록(건너뜀) | 통과 | `tests/test_v35_roster.py` |
| 자동 비밀번호 5000개 모두 쉬운 번호 아님(0000·1234·4321·0123·7890·1212·1122 등 제외) | 통과 | `test_auto_pin_never_easy` |
| 등록: 회원가입과 같은 해시+암호화, 기존 학생 덮어쓰기 없음, 한 트랜잭션(중간 실패 시 0명), 결과 파일(xlsx/csv) | 통과 | `test_register_*` |
| `/l/<토큰>` 바로 로그인 → /map, 잘못된 토큰 일반 안내·연속 실패 제한, 다시 발급 시 예전 카드 무효·로그아웃, 로그인 QR 끄기 | 통과 | `test_login_link_*` |
| 현장 회원가입 끔 → JOIN 태그·/join "선생님께 로그인 카드를 받으세요" | 통과 | `test_onsite_signup_switch` |
| 로그인 카드(A4 8장/쪽)·입장 안내 포스터·JOIN 카드 Wi-Fi QR, HTML 이스케이프, OpenCV 로 카드 QR(로그인·Wi-Fi) 해독 | 통과 | `test_login_cards_print`, `test_entrance_poster_and_join_card` (Chromium PDF 10명 → 2쪽 확인) |
| 학생 API·페이지·학생용 정적 파일 전체에 Wi-Fi 비밀번호 없음 | 통과 | `test_student_surfaces_never_contain_wifi_password` |
| 관리자 화면: 업로드 → 빨간 오류 줄 인라인 수정 → 다시 검사 → 등록 → 결과 / 다시 발급 버튼 / 카드 인쇄(모두 선택) / 스위치 | 통과(에뮬레이션) | `tests/ui_v35_roster_test.py` (Node + playwright, Chromium 데스크톱) |

**미검증**: 실제 휴대폰 카메라(삼성·아이폰 기본 카메라)로 인쇄된 Wi-Fi QR·로그인 QR 을 찍어 연결·로그인되는지, 실제 프린터 인쇄 크기·QR 인식 거리, 엑셀(Windows)에서 CP949 로 저장한 실제 명단 파일.

## v3.6 선물 교환 일괄 승인·수령 확인
| 항목 | 결과 | 근거 |
|---|---|---|
| 일괄 승인: 주문마다 자기 트랜잭션, 재고 부족 시 먼저 신청한 순, 실패는 대기 유지 + 사유, "승인 n건 / 실패 n건(재고 부족 n)" | 통과 | `tests/test_v36_orders.py::test_bulk_approve_per_order_and_first_come` |
| 코인 부족 신청은 대기 유지 | 통과 | `test_coin_short_stays_pending` |
| 같은 신청 두 번 승인(두 관리자·일괄+단건·스레드 6개 동시) → 1회만 차감 | 통과 | `test_double_approve_deducts_once` |
| 일괄 거절 사유(60자, 일반 텍스트) → 학생 알림·[내 선물] | 통과 | `test_bulk_reject_reason_in_notification_and_mygifts` |
| 상품·학년대·이름 필터 | 통과 | `test_band_product_name_filters` |
| 수령 번호 3000개 생성 고유 + DB 부분 고유 인덱스 | 통과 | `test_pickup_code_unique_many` |
| 수령: 번호 조회·완료, 이미 받음(HH:MM)·미승인·없음·거절 문구, 추가 차감 없음, QR 본인만 | 통과 | `test_pickup_flow_messages_and_no_extra_deduction` |
| 미수령 목록 이름순 + 인쇄 페이지 escape | 통과 | `test_unpicked_list_sorted_and_print` |
| 교환 신청 마감 후 신청 거부, 승인·수령은 계속, 종료 후 대시보드 강조 | 통과 | `test_shop_closed_refuses_but_approve_pickup_continue` |
| 관리자 화면: 전체 선택 → 확인 창(건수·코인·상품별 차감·남는 재고) → 더블 클릭 1회 처리 / 거절 프리셋 / 학생 320·430px 카드(QR 200px, 가로 넘침 없음) / 키보드 입력 + Enter 조회·완료 / 같은 번호 두 번 / 빠른 연속 스캔 두 번호 연달아 / 폴링으로 "받았어요 ✅" / 마감 배너·버튼 / 단독 화면 / 가짜 카메라로 웹캠 켜짐 / 권한 거부 안내 | 통과(에뮬레이션) | `tests/ui_v36_orders_test.py` (Node + playwright, Chromium, `--use-fake-device-for-media-stream`) |

**미검증**: 실제 USB 바코드·QR 스캐너(키보드 입력으로만 흉내), 실제 웹캠으로 학생 휴대폰 화면 QR 해독(가짜 카메라로 켜지는 것만 확인, 해독 정확도·거리 미확인), 실제 프린터 A4 인쇄, 실제 스마트폰 화면 밝기에서 QR 인식.

## v3.7 숨은 보물 태그
| 항목 | 결과 | 근거 |
|---|---|---|
| 첫 발견 지급(+20코인 축하 문구, 원장 kind=treasure 1건) | 통과 | `tests/test_v37_treasure.py::test_first_find_pays_and_celebrates` |
| 다시 찍기·재전송 1회만 지급 / 스레드 8개 동시 요청 1회 | 통과 | `test_rescan_and_resend_pay_once`, `test_concurrent_claims_pay_once` |
| 선착순 소진 "아쉽게도 보물이 모두 발견됐어요", 남은 자리 0(관리자·대시보드) | 통과 | `test_first_come_exhausted` |
| 코인 0: 지급 없이 발견만 기록, "+0코인" 없음 | 통과 | `test_zero_coins_records_find_without_pay` |
| 사용 안 함 / [행사 종료] 후 지급 없음(종료 후 발견 기록도 없음, 다시 진행 시 지급) | 통과 | `test_inactive_no_pay`, `test_after_event_end_no_pay_not_recorded` |
| 랭킹 포함 켜기/끄기(이미 받은 코인 소급, 학년대 순위·최종 순위 계산 포함), 꺼도 상점 사용 가능 | 통과 | `test_ranking_include_on_off`, `test_spend_treasure_coins_when_excluded` |
| 보물이 미션 수·완료율·전체 완료에 영향 없음 | 통과 | `test_treasure_not_a_mission` |
| 로그인 안 된 상태 → 로그인 → 같은 보물 흐름 복귀 | 통과(API·UI) | `test_login_redirect_returns_to_treasure`, `tests/ui_v37_treasure_test.py` |
| 토큰 필수 보물, 관리자 휴대폰 찍기(지급 없음), 인쇄(NFC 전용 기본·보물별 QR)·CSV 보물 열, 입력 검증·escape | 통과 | `test_token_required_treasure` 외 |
| 320px 축하 화면·이미 찾음·지도 "찾은 보물 n/m"·힌트 가로 넘침 없음, 관리자 패널·대시보드 | 통과(에뮬레이션) | `tests/ui_v37_treasure_test.py` (Node + playwright, Chromium 320×640) |

**미검증**: 실제 NFC 태그를 실제 Android·iPhone 으로 찍어 보물 화면이 열리는지, 금속 면·숨긴 위치에서의 인식 거리, 실제 프린터 인쇄.

## v3.7 전체 공지 · 🙋 선생님 도와주세요

| 항목 | 결과 | 근거 |
|---|---|---|
| 공지 보내기(60자·HTML 은 글자로), 학년대 대상, 1분·5분 자동 내림(시계 주입), [공지 내리기](전체·1건), 기록 유지, 빠른 공지 문구(데이터) | 통과 | `tests/test_v37_notice_help.py` |
| 새 조회 없이 기존 응답(지도·상점·랭킹·내 정보·게임 소개·일시정지·결과, /board·시상 화면)에 `xnotice` 덧붙임 | 통과 | `test_announce_send_reaches_existing_polls_as_plain_text`, `test_announce_on_play_screens` |
| 게임 조작 화면에 띠·버튼 없음, 게임 중 보낸 공지는 일시정지·결과 화면에 표시, ✕ 닫기 유지·새 공지 다시 표시, /board 크게·시상 화면 | 통과(에뮬레이션) | `tests/ui_v37_notice_help_test.py` (Chromium 320×640 · 1280×720) |
| 도움 요청: 로그인 필수, 1명 1건, 해결 후 1분 재요청 제한, 마지막 태그 위치·시각·요청 화면 저장, [가는 중] 학생 화면 반영, 해결 기록, 이유 번역(ru·zh) 데이터 | 통과 | `tests/test_v37_notice_help.py`, `tests/ui_v37_notice_help_test.py` |
| 관리자 대시보드 맨 위 목록·메뉴 배지·새 요청 알림음 호출(횟수)·소리 끄기 기억·학생 관리 바로 가기, 선생님 휴대폰 띠 | 통과(에뮬레이션) | `tests/ui_v37_notice_help_test.py` |

**미검증**: 실제 휴대폰의 '중요' 공지 진동(navigator.vibrate — 헤드리스에서는 호출 여부만 확인, 아이폰 Safari 는 진동 API 미지원이라 건너뜀), 관리자 PC 의 실제 알림음 소리(WebAudio, 브라우저 자동 재생 제한으로 관리자 화면을 한 번 클릭한 뒤부터 소리 남), 실제 휴대폰·교실 TV 에서의 표시.

## v3.8 NFC 태그 등록 간소화 — 휴대폰 한 대로 기록·확인·설치 장소 입력

| 항목 | 결과 | 근거 |
|---|---|---|
| 등록 도우미 토큰 만들기·QR, 처음 연 휴대폰 1대만(다른 휴대폰 403), 잘못된·추측 토큰 거절 | 통과 | `tests/test_v38_tag_setup.py::test_token_create_bind_one_phone` |
| 만료(시계 주입): 안 열고 30분 → 만료, 연결 후 계속 사용해도 만든 때부터 30분 지나면 쿠키 무효·학생 폰과 같은 동작 | 통과 | `test_token_expire_with_clock` |
| [새로 만들기]·[도우미 끝내기] → 예전 토큰·쿠키 즉시 무효 / 휴대폰 [등록 끝내기] → 쿠키 삭제 | 통과 | `test_regenerate_invalidates_old_token_and_cookie`, `test_helper_end_restores_normal` |
| 도우미 쿠키로 관리자 API·관리자 인쇄·학생 API(내 정보·지도·상점·주문)·코인 지급 불가, 상태 응답에 학생 이름·코인·접속 수 없음, X-CG 없는 POST 거절 | 통과 | `test_helper_cannot_reach_admin_or_student_data` |
| 도우미 폰 `/t/<코드>` → 확인 화면(DB 태그 이름 + 연결 게임 이름), 학생 폰 → 게임(지금과 동일), 학생 접속 수 미포함 | 통과 | `test_helper_scan_confirmation_vs_student` |
| 확인 상태·시각·접속 주소·설치 장소 저장, 관리자 목록 "기록 확인됨(시각)" 열 | 통과(API·UI) | 같은 테스트, `tests/ui_v38_tag_setup_test.py` |
| 찍지 않으면 절대 확인 안 됨([기록했어요]·장소 저장만으로 불가) | 통과 | `test_never_verified_without_scan` |
| 다른 태그 찍음 → "지금 찍은 태그는 … 입니다. 이 태그로 확인할까요?", [확인] 전에는 미확인, 찍지 않은 태그로는 확인 불가, [취소], 10분 뒤 불가 | 통과(API·UI) | `test_different_tag_prompt`, UI 테스트 |
| 토큰 필수 태그를 토큰 없이 쓴 경우 확인 안 됨 | 통과 | `test_require_token_tag_wrong_url_not_verified` |
| 서버 주소 변경 → "주소 변경으로 재기록 필요", 대시보드·프로그램 창 경고("태그 n개 재기록 필요"), 새 주소로 다시 찍으면 확인됨, [재기록 필요만 보기] | 통과(API·UI) | `test_address_change_needs_rewrite`, UI 테스트 |
| 기존 관리자 휴대폰 확인·새 카드(NEW) 등록 흐름 유지 + 접속 주소 기록, 새 카드도 도우미 목록에 표시 | 통과 | `test_admin_phone_verify_records_host` |
| 연속 모드: 저장 후 다음 미확인 카드 자동 펼침, 자동 복사 막힘 → [URL 복사] 강조 | 통과(에뮬레이션) | `tests/ui_v38_tag_setup_test.py` |
| 복사 실패(Clipboard API 거부 + execCommand 실패로 바꿔 끼움) → "주소를 길게 눌러 복사하세요" | 통과(에뮬레이션) | 같은 UI 테스트 |
| 자주 쓰는 설치 장소(데이터, 관리자 수정) | 통과 | `test_location_presets` |
| 태그 기록 순서표 A4(순번·코드·이름·작은 QR·URL·장소 빈칸·☐) + 번호 스티커 | 통과 | `test_print_order_sheet_and_stickers`, UI 테스트 |
| 업체 기록 주문 CSV(UTF-8 BOM, 순번·태그 코드·기록할 URL·NTAG215 권장·라벨 문구, 수식 실행 방지, 보물 라벨은 코드만) | 통과 | `test_vendor_order_csv` |
| 도우미 화면 320/375/430px 가로 넘침 없음(목록·대기·확인·다른 태그·필터), 터치 대상 48px 이상 | 통과(에뮬레이션) | `tests/ui_v38_tag_setup_test.py` (Node + playwright, Chromium) |
| 스키마 추가만(tag_setup_tokens 표, tags.verified_host·verified_by 열, 시작 백업 뒤) · 기존 `tests/test_api.py` 포함 백엔드 전체 | 통과 | `test_schema_added_only`, `python -m pytest -q tests/test_*.py` |

**미검증**: 실제 NFC Tools 앱으로 태그에 URL 쓰기, 실제 Android·iPhone 으로 태그를 찍었을 때 도우미 쿠키가 있는 같은 브라우저로 열리는지(기본 브라우저가 다르거나 iPhone 에서 QR 을 다른 앱으로 연 경우 쿠키가 없어 학생 화면이 열릴 수 있음), 실제 휴대폰 브라우저의 Clipboard API·execCommand 복사 동작과 연속 모드 자동 복사 허용 여부(HTTP 에서는 Clipboard API 가 없을 수 있음), 실제 프린터 인쇄(순서표·스티커 크기), 업체 납품 태그.

## v3.4 학년대별 랭킹 · 러시아어·중국어 도움말
| 항목 | 결과 | 근거 |
|---|---|---|
| 기본 학년대·학년으로 자동 분류, 학년 변경 시 바로 이동, "학년 확인 필요" 학생은 전체 탭에만, 학년대 구성 변경·검증(데이터 `settings.rank_groups`) | 통과 | `tests/test_v34_ranking.py` |
| 탭별 순위·동점 공동 순위, 대형 화면 모드(학년대 순환·빈 학년대), 대시보드 통계, CSV·xlsx 내보내기(이름·학년만), 결과 후 순위 상승 안내 | 통과 | 같은 파일 |
| 도움말 문구 데이터(`settings.help_texts`) 완비·길이 제한, 언어 선택·계정에 저장·한국어 대체, 관리자 편집·되돌리기, 모든 manifest 카드에 `text_ru`/`text_zh` | 통과 | `tests/test_v34_help.py` |
| 학생 화면 랭킹 탭·도움말 언어 전환 320~430px | 통과(에뮬레이션) | `tests/ui_v34_ranking_test.py`, `tests/ui_v34_help_test.py` |

**미검증**: 러시아어·중국어 원어민 검토(기계적으로 작성한 번역), 실제 TV 화면에서 대형 랭킹 글자 크기.

## v3.5 붐빔 안내 · 서버 컴퓨터 보호
| 항목 | 결과 | 근거 |
|---|---|---|
| 미션별 붐빔(진행 중 세션 + 최근 태그, 학생 1명 1회), 덜 붐비는 미완료 미션 추천(동률은 순서), 모두 붐빌 때 최소, 순서 모드 유지, 기준값 설정, 학생 API 에 이름·인원 없음, 30초 캐시, 대시보드 5분 빨간 경고 | 통과 | `tests/test_v35_crowd.py`, `tests/ui_v35_crowd_test.py` |
| 서버 스레드 강제 종료 → 3초 안에 자동 재시작·창 기록 | 통과 | `tests/test_v35_server_protect.py` |
| 자동 백업 10분마다·24개 보관·행사 상태와 무관(시작 백업과 따로 정리) | 통과(시계 주입) | 같은 파일 |
| 절전 방지·배터리 경고·Windows 시작 시 자동 실행 → Linux 에서는 아무 일도 안 함(오류 없음) | 통과 | 같은 파일 |
| 태그로 들어온 주소와 현재 서버 주소가 다르면 IP 변경 경고 | 통과 | 같은 파일 |

**미검증**: 실제 Windows 노트북에서 절전 방지(SetThreadExecutionState)·배터리 상태·시작 프로그램 바로가기(.lnk) 생성, 실제 공유기에서 IP 가 바뀌는 상황.

## v3.6 행사 종료 · 최종 순위 · 시상 (수정 지시 반영: 시간 제한 없음)
| 항목 | 결과 | 근거 |
|---|---|---|
| 아무리 오래 지나도(시계 48시간 진행) 자동 종료·자동 마감 없음 | 통과 | `tests/test_v36_event.py::test_no_automatic_end_however_long` |
| [행사 종료] 뒤 새 게임 시작 거절, 종료 전에 시작한 게임은 유예 시간(기본 120초, 관리자 설정 0~3600초) 안에 내면 보상, 그 뒤 0코인 | 통과 | `test_end_blocks_new_games_and_grace_rewards`, `test_grace_is_admin_configurable` |
| [행사 다시 진행] → 보상 재개 / 교환 신청은 [교환 신청 마감] 버튼으로만 닫힘·다시 받기 | 통과 | `test_resume_event_restores_rewards`, `test_shop_closes_only_by_button` |
| 종료 상태는 서버를 다시 켜도 유지 | 통과 | `test_ended_state_survives_restart` |
| 학생·관리자 화면·스크립트 어디에도 남은 시간·카운트다운 없음 | 통과 | `test_no_remaining_time_or_countdown_anywhere` |
| 최종 순위 확정본: 종료 후 자동 1회 저장, 이후 기록이 바뀌어도 [최종 순위 다시 계산] 전에는 그대로, 대형 화면 "최종 순위" | 통과 | `tests/test_v36_final.py` |
| 시상 화면: 학년대별 3위→1위 순서 공개, 동점 함께, 0코인 제외 / 시상 명단 A4·상장 A5 인쇄(이스케이프) / 엑셀 6장(비밀번호·토큰 없음, 수식 실행 방지) / 결과 백업 zip | 통과 | 같은 파일 |
| 관리자 [행사 종료] 확인 문구 → 종료 → 지도 안내 띠 → 시상 화면 공개 | 통과(에뮬레이션) | `tests/ui_v36_event_test.py` |

**미검증**: 실제 프린터로 시상 명단·상장 인쇄, 실제 TV·프로젝터에서 시상 화면(꽃가루 효과 성능), Windows 엑셀에서 내보낸 파일 열기.

## 3.10.0 종합 결과 (v3.4 · v3.5 · v3.6(수정) · v3.7 · v3.8 통합 후, 2026-12-10)
| 종류 | 명령 | 결과 |
|---|---|---|
| 백엔드 전체(기존 `test_api.py` 포함) | `python -m pytest -q tests/test_*.py` | **143 passed** |
| 기능별 화면 테스트 9개 파일(v3.4~v3.8) | `python -m pytest -q tests/ui_v3*_test.py` | **24 passed** |
| 기존 휴대폰 화면·게임 자동 완주 | `python -m pytest -q tests/ui_mobile_test.py` | **17 passed** (13분) |
| Windows exe | Wine 에서 PyInstaller 빌드 → `--headless` 실행, 새 DB 생성·추가 표 생성·`/setup`·`/board?mode=awards`·`/api/board/awards` 응답 확인 | 통과(Wine, 실제 Windows 미검증) |

**미검증(실제 기기·현장 필요)**: 실제 Android·iPhone, NFC 태그 인식·NFC Tools 기록, 진동, 알림음(삐 소리), 웹캠 QR 인식, USB 바코드 스캐너, 프린터 인쇄(로그인 카드·순서표·스티커·시상 명단·상장), 실제 TV·프로젝터, 실제 Windows(절전 방지·자동 실행·배터리), 러시아어·중국어 원어민 검토.

## 4.1.10 종합 결과 (v4.1 현장 보드게임 ~ v4.1.10 선물 상점 끄기, 2026-12-14)
**환경**: Linux 클라우드 컨테이너, Python 3, Chromium(Playwright) 휴대폰 화면 흉내(320·375·430px, 터치). 실제 휴대폰·NFC 태그·학원 Wi-Fi·Windows 는 쓰지 못했습니다.

### 자동 테스트
| 종류 | 결과 |
|---|---|
| 백엔드 `pytest tests` (UI 제외) | **208 / 208 통과** (이번에 추가 65개: 현장 게임 47, 학생 알림 8, 상점 끄기 10) |
| 버전별 UI 테스트 `tests/ui_v*_test.py` (v3.4 ~ v4.1.10, 12개 파일) | **27 / 27 통과** |
| 휴대폰 화면·게임 자동 완주 `tests/ui_mobile_test.py` | **17 / 17 통과** (첫 실행 10개 실패: 관리자 미리보기(`?preview=1`)에서 v4.1 `station_alert.js` 가 학생 세션 없이 `/api/stations/me` 를 4초마다 불러 401 콘솔 오류 → 미리보기에서는 실행하지 않게 고친 뒤 통과) |

### 확인한 내용 (에뮬레이션·자동 테스트)
- 현장 게임: 초기 구성안 설치·두 번 실행해도 같은 결과(멱등)·관리자 수정값 유지, 줄 서기·차례 호출·미도착(한 번 뒤로)·예상 시간, 끝났어요/도움 호출 중복 없음, 결과 입력 4방식·여러 판 합계·팀전, **같은 결과를 두 번·동시에 보내도 보상 1번**, 보상 횟수 제한, 결과 취소(코인 되돌림·교환으로 쓴 경우 거부), 비밀번호 5회 오류 5분 잠금·서버 재시작 후 유지, 호출판 세션으로 관리자 API 403, 공인 IP 에서 호출판 로그인·조회 거부(쿠키가 있어도), 학생 응답에 비밀번호·해시·토큰 없음, 서버 재시작 후 줄·경기·타이머 복구, 경기 타이머(준비·경기·먼저 끝·다시 하기·강제 종료·자동 호출).
- 학생 알림: 표시 후 **9.5~11.5초 사이에 사라짐**(10초 설정), 소리 기록 1번, 새로고침·다시 로그인·폴링 반복에도 다시 안 뜸, 누르고 있으면 멈춤, ✕·위로 밀기·누르면 이동, 5개 동시 → 2개 + "+3"·소리 1번, 🔔 배지 "10"·알림함 최신순·열면 배지 0, 학생/관리자 소리 끄기, "내릴 때까지" 공지는 띠 유지·시간 공지는 알림 상자, 320/375/430px 가로 넘침 없음, 다른 학생 알림 "봤음" 처리 불가.
- 상점 끄기: 새 설치·기존 DB 업데이트 모두 기본 꺼짐 + 기록, 대기 신청 취소·미수령 유지·백업, 학생 상점 API 403·`/shop`·SHOP 태그 → 지도, 도움말 ko/ru/zh 에 교환 문구 없음, 코인 표시 문구, 태그 인쇄·홍보 슬롯·대시보드·최종 결과 Excel, 다시 켜면 원래대로.
- 학생 화면 정적 파일에 "남은 시간"·"행사 타이머" 문구 없음(규칙 13, 테스트로 확인).

### 미검증 (실제 기기·현장에서 확인 필요)
| 항목 | 결과 |
|---|---|
| 실제 휴대폰(Android Chrome·삼성 인터넷·iPhone Safari)에서 현장 게임 참가·줄 서기·차례 알림 | **미검증** |
| 알림 소리·진동 실제 재생 (Web Audio 는 첫 터치 뒤에만 재생, 진동은 iPhone 미지원) | **미검증** — 테스트는 재생 "기록"만 확인 |
| iPhone 무음 스위치·방해 금지 모드에서 소리 | **미검증** (무음이면 안 나는 것이 정상일 가능성 높음) |
| 노치·홈 바 기기에서 알림 상자 위치(safe-area) | **미검증** |
| BOARD 태그 NFC 인식 → `/station/<id>` 열림 | **미검증** |
| 여러 휴대폰 동시 경기 타이머 표시 맞춤(서버 시각 보정) | **미검증** — 한 브라우저에서 시각 차이 흉내만 |
| 선생님 호출판 "학원 Wi-Fi 안에서만" (실제 공유기·외부망 차단) | **미검증** — 사설 IP 판정 로직만 테스트 |
| 바닥 게임(원숭이 꼬리·엉덩이 털기) 공간·안전, 실제 게임 시간 적절성 | **미검증** |
| 러시아어·중국어 새 도움말 문구(상점 없는 코인 안내 등) | **원어민 검수 필요** |
