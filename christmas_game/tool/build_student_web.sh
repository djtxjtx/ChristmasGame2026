#!/usr/bin/env bash
# 학생 웹(Flutter) 오프라인 빌드 → 내용 해시 이름 + 미리 압축 → Dart 서버 프로그램 폴더(web/)에 넣기.
#
#   tool/build_student_web.sh [--program-dir <폴더>] [--no-wasm] [--skip-build]
#
#   1) 코드 생성: dart run tool/gen_game_registry.dart + flutter pub get
#   2) flutter build web --release --no-web-resources-cdn --base-href /  (--wasm: Wasm + JS 대체 둘 다 들어 있는 빌드)
#   3) python3 tool/fingerprint_web.py  → 해시 이름·참조 고치기·.gz/.br 만들기
#   4) <프로그램 폴더>/web 에 복사. seed/·static/(packages/server/assets)과
#      games/<모듈>/{manifest.json,assets/} 도 저장소 것으로 맞춘다 → 바로 `server --program-dir <폴더>` 로 실행할 수 있다.
# 기본 프로그램 폴더: christmas_game/build/server_program
# 외부 인터넷 없이(행사장) 돌아가도록 CanvasKit·글꼴은 모두 빌드 안에 들어간다(--no-web-resources-cdn).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"                 # christmas_game
APP="$ROOT/apps/student_web"
PROGRAM_DIR="$ROOT/build/server_program"
WASM=1
SKIP_BUILD=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --program-dir) PROGRAM_DIR="$2"; shift 2 ;;
    --no-wasm) WASM=0; shift ;;
    --skip-build) SKIP_BUILD=1; shift ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "알 수 없는 옵션: $1" >&2; exit 64 ;;
  esac
done

FLUTTER="$(command -v flutter || echo /opt/flutter-sdk/flutter/bin/flutter)"
DART="$(command -v dart || echo /opt/flutter-sdk/flutter/bin/cache/dart-sdk/bin/dart)"
PY="$(command -v python3 || command -v python)"

OUT_NAME=web
[[ $WASM == 1 ]] && OUT_NAME=web_wasm
BUILD="$APP/build/$OUT_NAME"

if [[ $SKIP_BUILD == 0 ]]; then
  echo "== 1) 코드 생성 (게임 레지스트리)"
  (cd "$ROOT" && "$DART" run tool/gen_game_registry.dart && "$FLUTTER" pub get >/dev/null)
  echo "== 2) flutter build web ($([[ $WASM == 1 ]] && echo 'Wasm + JS 대체' || echo 'JS'))"
  ARGS=(build web --release --no-web-resources-cdn --base-href / -o "$BUILD")
  [[ $WASM == 1 ]] && ARGS+=(--wasm)
  rm -rf "$BUILD"   # flutter build 는 출력 폴더를 비우지 않아 예전 지연 조각이 남는다
  (cd "$APP" && "$FLUTTER" "${ARGS[@]}")
fi

echo "== 3) 해시 이름 + 미리 압축"
STAGE="$ROOT/build/student_web_dist"
"$PY" "$ROOT/tool/fingerprint_web.py" "$BUILD" "$STAGE"

echo "== 4) 프로그램 폴더: $PROGRAM_DIR"
mkdir -p "$PROGRAM_DIR"
for d in seed static; do
  rm -rf "$PROGRAM_DIR/$d"; cp -r "$ROOT/packages/server/assets/$d" "$PROGRAM_DIR/$d"
done
rm -rf "$PROGRAM_DIR/games"
for g in "$ROOT"/packages/games/*/; do
  m="$(basename "$g")"
  [[ -f "$g/manifest.json" ]] || continue
  mkdir -p "$PROGRAM_DIR/games/$m"
  cp "$g/manifest.json" "$PROGRAM_DIR/games/$m/"
  if [[ -d "$g/assets" ]]; then cp -r "$g/assets" "$PROGRAM_DIR/games/$m/"; fi
done
# 새 web/ 을 옆에 만든 뒤 바꿔 끼운다(서버가 도는 중이어도 반쯤 복사된 폴더를 내주지 않도록)
rm -rf "$PROGRAM_DIR/web.new"
cp -r "$STAGE" "$PROGRAM_DIR/web.new"
rm -rf "$PROGRAM_DIR/web.old"
[[ -d "$PROGRAM_DIR/web" ]] && mv "$PROGRAM_DIR/web" "$PROGRAM_DIR/web.old"
mv "$PROGRAM_DIR/web.new" "$PROGRAM_DIR/web"
rm -rf "$PROGRAM_DIR/web.old"
echo "완료. 실행: (cd $ROOT/packages/server && $DART run bin/server.dart --program-dir $PROGRAM_DIR --port 8080)"
