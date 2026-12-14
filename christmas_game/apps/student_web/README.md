# student_web — 크리스마스 미션 학생용 사이트 (Flutter Web, v4.0)

## 한국어 요약

- legacy `static/student/*` 학생 화면을 Flutter Web 으로 옮겼다: 가입·로그인, 미션 지도(진행률·완료 도장·별·혼잡도 색·추천·행사 종료 띠·보물 수·순서/자유 모드),
  미션 소개(`/#/play/<id>`, 게임 본체 자리는 **GameHost 자리 표시**), 선물 상점(신청·취소·마감·내 선물·수령 번호 + QR), 랭킹(학년대 탭)·교실 대형 화면·시상 화면,
  내 정보·도움말 언어(한국어/러시아어/중국어), 안내 화면, 숨은 보물, Wi-Fi 연결 테스트, NFC 태그 등록 도우미(`/#/setup`), 정보·라이선스.
- 공지 띠(서버 `xnotice`)는 게임 조작 중에는 숨기고, 🙋 선생님 도와주세요(이유 5개)는 지도·상점·소개 화면에 있다. 홍보 슬롯은 고정 크기, 게임 중에는 없다. 협찬·게임 이름·학년대·번역 문구는 코드에 없고 모두 서버 데이터.
- **외부 요청 0**: CanvasKit·글꼴·이모지 모두 같은 서버에서. 한글 글꼴은 Pretendard 를 잘라 기본(2,350자)만 처음에 받고, 드문 음절은 필요할 때만 받는다(→ `FONTS.md`). 이모지는 Twemoji 그림 묶음.
- 러시아어·중국어 도움말과 관리자가 쓴 글 중 글꼴에 없는 글자는 브라우저 DOM `textContent` 로 그린다(HTML 해석 없음).
- 첫 접속 전송량(gzip): Chromium **3.72 MiB**(JS 빌드) / **3.27 MiB**(Wasm 빌드), Safari·Firefox 추정 **4.54 MiB** — 목표 5MB 이하.
- 확대(핀치 줌)를 막지 않는다. 서비스 워커·PWA 없음. 세로 화면 기본, 휴대폰을 눕히면 안내(닫기 가능).
- 자동 검사: `python test_e2e/run_all.py` → 320/375/430px 휴대폰 흐름 + IME + 기타 화면 + 등록 도우미 + 전송량 + 렌더러 비교, **84/84 통과** (Chromium 에뮬레이션).
- **미검증**: 실제 Android·iPhone(삼성 키보드·Gboard·iOS 한글 입력, 핀치 확대, 진동, 주소창 높이 변화, Safe Area), Safari·Firefox 렌더링(Playwright 에 Chromium 만 있음), 실제 NFC 태그.

## 실행

```bash
# 빌드 (외부 CDN 없이)
flutter build web --release --no-web-resources-cdn --base-href /
flutter build web --release --wasm --no-web-resources-cdn --base-href / -o build/web_wasm   # 선택

# 개발용: legacy 서버 + 프록시(같은 출처)
cd ../../../legacy_python && CG_DATA_DIR=/tmp/cg_dev python -m app.main --headless --port 8080 &
cd ../christmas_game && python tool/dev_proxy.py --build apps/student_web/build/web --upstream http://127.0.0.1:8080 --port 8090
# → http://127.0.0.1:8090/#/join , http://127.0.0.1:8090/t/<태그코드>, /board, /net-test

# 전체 E2E (빌드 포함, 임시 데이터 폴더 사용)
python test_e2e/run_all.py              # --skip-build, --no-wasm, --shots <폴더>
```

필요: Flutter 3.50.x, Node.js + `playwright`(Chromium), Python 3 (`brotli` 모듈이 있으면 brotli 크기도 계산).

## 구조

| 경로 | 내용 |
|---|---|
| `lib/main.dart` | 해시 URL 전략, Riverpod `UncontrolledProviderScope`, go_router, 첫 프레임 뒤 HTML 로딩 화면 제거, 가로 화면 안내, 토스트 |
| `lib/src/router.dart` | 화면 주소. 해시 밖 `/board`·`/net-test` 처리 (`initialLocation`) |
| `lib/src/api.dart` | `fetch` 래퍼(같은 출처만), `xnotice` 꺼내기 |
| `lib/src/state.dart` | 도움말 언어, 공지/도움 요청 상태, 게임 중 여부, 저사양 모드 |
| `lib/src/pages/*` | 각 화면 |
| `lib/src/play/play_host.dart` | **게임 연결 지점(seam)** — 소개 화면 + GameHost 자리. game_kit 의 `GameHost` 는 이 파일에서만 붙인다 |
| `lib/src/text/*` | `CGText`(글꼴 범위 검사·이모지 그림·확장 글꼴 지연 로딩), `DomText`(DOM textContent), 글꼴 범위(생성 파일) |
| `lib/src/ui/*` | 공통 위젯, 도움말 창, 공지 띠·도와주세요, 홍보 슬롯, NFC 안내, QR, 색종이 |
| `web/index.html`, `web/flutter_bootstrap.js` | 순수 HTML 로딩 화면 "불러오는 중… 🎄", 로컬 `fontFallbackBaseUrl`, 핀치 확대 허용 |
| `test_e2e/` | Node Playwright 검사 + `run_all.py` 실행기 + `size_report.py` |
| `ROUTES.md` / `FONTS.md` / `LICENSES.md` | 서버 이식용 주소표 / 글꼴·이모지 방식 / 라이선스 |
| `../../tool/dev_proxy.py` | 개발용 프록시(표준 라이브러리만) |
| `../../tool/fonts/build_student_fonts.py`, `../../tool/emoji/build_emoji.py` | 글꼴 묶음·이모지 그림 묶음 생성 |

## 렌더러 지원 표 (Chromium 158 헤드리스, 375px 휴대폰 에뮬레이션)

| 경우 | WasmGC | 받은 코드 | 그리기 엔진 | 첫 화면 |
|---|---|---|---|---|
| JS 빌드 | 있음 | main.dart.js (dart2js) | CanvasKit (chromium 변형) | ✅ |
| Wasm 빌드 | 있음 | main.dart.wasm (dart2wasm) | skwasm | ✅ |
| Wasm 빌드, `--js-flags=--no-experimental-wasm-gc` | 있음 (플래그가 듣지 않음) | main.dart.wasm | skwasm | ✅ |
| Wasm 빌드, WasmGC 없음 흉내(`WebAssembly.validate` GC 검사 → false) | 없음 | main.dart.js | CanvasKit | ✅ (대체 동작 확인) |
| JS 빌드, WebGL 끔 | 있음 | main.dart.js | CanvasKit | ✅ |
| Wasm 빌드, WebGL 끔 | 있음 | main.dart.js (로더가 JS 로 대체) | CanvasKit | ✅ |
| Safari / Firefox / 실제 휴대폰 | — | — | — | **미검증** |

## 한글 입력(IME)

Flutter `TextField` 그대로 쓴다. CDP `Input.imeSetComposition`(ㄱ→기→김 …) + `Input.insertText` 로 조합·확정을 흉내 낸 검사에서
조합 중 글자·확정 결과·다른 칸으로 옮긴 뒤 값이 모두 맞았고(`김산타`), 공백 제거 규칙도 조합을 깨지 않았다 → DOM `<input>` 대체는 쓰지 않았다.
실제 휴대폰 키보드는 **미검증**.

## 알려진 한계

- 게임 본체(GameHost)·일시정지·결과 화면은 아직 없다(자리 표시). 공지 띠는 `playingProvider` 로 숨기며, GameHost 가 붙으면 일시정지·결과 때 다시 보이게 하면 된다.
- 접근성(semantics) 트리는 `?semantics=1` 또는 `localStorage.cg_semantics=1` 일 때만 켠다(E2E 용). 화면 읽기 프로그램 사용자는 Flutter 의 "접근성 켜기" 버튼으로 켤 수 있다.
- 빌드에 `flutter_service_worker.js`(엔진이 만드는 자기 해제용 파일)가 생기지만 등록하지 않는다(검사: 등록 0개).
