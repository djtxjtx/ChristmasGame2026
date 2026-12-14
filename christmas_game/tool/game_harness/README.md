# 게임 하네스 (tool/game_harness)

미니게임 하나를 서버 없이 단독 실행한다 (legacy `tools/harness.html` 의 Flutter 판).
가짜 서버가 manifest 규칙으로 결과를 검증하고 결과 JSON 을 화면 아래에 보여 준다.

```bash
cd christmas_game
dart run tool/gen_game_registry.dart          # 새 게임을 추가했으면 먼저
cd tool/game_harness
flutter build web --release --no-web-resources-cdn
python3 -m http.server 8765 -d build/web      # → http://localhost:8765/?module=_template&level=lv3&mode=normal
```

쿼리: `module`, `level`(lv1~lv6), `mode`(normal·assist·challenge), `seed`, `lowfx=1`, `lang=ru|zh`,
`shift=1`(한 단계 쉽게/어렵게 버튼), `countdown=0`, `offline=N`(처음 N번 제출 실패 흉내).

자동 확인: `node e2e/play_template.mjs` (Playwright, 320px·430px 터치 에뮬레이션으로 끝까지 플레이).
