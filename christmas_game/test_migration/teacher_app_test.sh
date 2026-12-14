#!/usr/bin/env bash
# 5단계: 교사용 데스크톱 앱(Flutter, Linux)으로 Python 판 데이터 폴더 사본을 연다.
#   teacher_app_test.sh <데이터 폴더(원본은 건드리지 않음)> <teacher_expect.json>
# 다른 작업이 공용 apps/teacher_desktop/build/linux 를 쓰고 있을 수 있어서 작업 공간을 따로 복사해(빌드 폴더 제외) 그 안에서 돌린다.
# 환경변수: FLUTTER(기본 /opt/flutter-sdk/flutter/bin/flutter), CG_TEACHER_WS(복사본 위치), CG_XVFB_DISPLAY(기본 84)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WS="$(cd "$HERE/.." && pwd)"
SRC_DATA="$1"
EXPECT="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
FLUTTER="${FLUTTER:-$(command -v flutter || echo /opt/flutter-sdk/flutter/bin/flutter)}"
COPY="${CG_TEACHER_WS:-$HERE/.teacher_ws}"
WORK="$(dirname "$EXPECT")"
DATA="$WORK/teacher_data"
DISP="${CG_XVFB_DISPLAY:-84}"

echo "· 작업 공간 사본: $COPY"
mkdir -p "$COPY"
# 소스만 복사(빌드 결과·.dart_tool·스크린샷 제외). 사본의 build/ 는 다음 실행 때 다시 쓰도록 남겨 둔다.
(cd "$WS" && tar -cf - --exclude='./test_migration' --exclude='build' --exclude='.dart_tool' --exclude='node_modules' \
  --exclude='screenshots' --exclude='ephemeral' .) | (cd "$COPY" && tar -xf -)
cp "$HERE/teacher_app/legacy_data_test.dart" "$COPY/apps/teacher_desktop/integration_test/legacy_data_test.dart"

echo "· 데이터 폴더 사본: $DATA"
rm -rf "$DATA"
cp -a "$SRC_DATA" "$DATA"

cd "$COPY"
"$FLUTTER" pub get --offline >/dev/null 2>&1 || "$FLUTTER" pub get
cd "$COPY/apps/teacher_desktop"
export CG_MIGRATION_DATA="$DATA" CG_MIGRATION_EXPECT="$EXPECT" CG_SCREENSHOT_DIR="$WORK/teacher_screenshots"
unset CG_DATA_DIR CG_TEST_HOOKS
xvfb-run -n "$DISP" -s "-screen 0 1680x1050x24" "$FLUTTER" test integration_test/legacy_data_test.dart -d linux
