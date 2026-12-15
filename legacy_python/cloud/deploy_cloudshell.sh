#!/usr/bin/env bash
# v4.7.1 — Google Cloud Shell 에서 한 번에 배포하기 (GitHub 비밀 값·서비스 계정 키 필요 없음)
#
# 쓰는 곳: Google Cloud 콘솔 오른쪽 위 [>_ Cloud Shell 활성화] 로 연 터미널
# 쓰는 사람: Firebase 프로젝트의 소유자(로그인한 본인 Google 계정 권한으로 배포)
# 실행:
#   git clone https://github.com/djtxjtx/ChristmasGame2026.git && bash ChristmasGame2026/legacy_python/cloud/deploy_cloudshell.sh
#
# .github/workflows/deploy-cloud.yml 과 같은 일을 한다. 몇 번을 다시 실행해도 같은 결과(이미 있으면 건너뜀).
# 서버는 항상 1대(max-instances=1)만 띄운다(SQLite + Litestream).
# 비밀 값(관리자 첫 비밀번호)은 화면에 보이지 않게 입력받아 Secret Manager 에만 넣는다.
set -euo pipefail

PROJECT="${FIREBASE_PROJECT_ID:-psbbemysanta}"
REGION="${GCP_REGION:-asia-northeast3}"
SITE_VAR="${FIREBASE_HOSTING_SITE:-}"
SERVICE="christmas-game"
RUNTIME_SA_NAME="cg-run"
SECRET_NAME="cg-admin-initial-password"
FIREBASE_TOOLS_VERSION="14.27.0"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$HERE/.." && pwd)"
BUCKET="${PROJECT}-cg-data"
RUNTIME_SA="${RUNTIME_SA_NAME}@${PROJECT}.iam.gserviceaccount.com"
SITE="${SITE_VAR:-$PROJECT}"
PUBLIC_URL="${PUBLIC_URL:-https://${SITE}.web.app}"

say() { printf '\n\033[1;32m▶ %s\033[0m\n' "$*"; }
fail() { printf '\n\033[1;31m✖ %s\033[0m\n' "$*" >&2; exit 1; }

say "프로젝트: $PROJECT · 지역: $REGION · 주소: $PUBLIC_URL"
gcloud config set project "$PROJECT" >/dev/null
gcloud projects describe "$PROJECT" >/dev/null 2>&1 \
  || fail "프로젝트 $PROJECT 에 접근할 수 없습니다. Cloud Shell 오른쪽 위 계정이 Firebase 프로젝트 소유자 계정인지 확인하세요."

say "1/8 필요한 기능 켜기 (처음에는 1~2분 걸림)"
gcloud services enable run.googleapis.com cloudbuild.googleapis.com \
  artifactregistry.googleapis.com secretmanager.googleapis.com \
  storage.googleapis.com firebasehosting.googleapis.com iam.googleapis.com

say "2/8 서버 실행용 계정"
if ! gcloud iam service-accounts describe "$RUNTIME_SA" >/dev/null 2>&1; then
  gcloud iam service-accounts create "$RUNTIME_SA_NAME" --display-name "Christmas game server"
  sleep 10
fi

say "3/8 데이터 보관 버킷 gs://$BUCKET"
if ! gcloud storage buckets describe "gs://$BUCKET" >/dev/null 2>&1; then
  gcloud storage buckets create "gs://$BUCKET" --location "$REGION" \
    --uniform-bucket-level-access --public-access-prevention
fi
gcloud storage buckets add-iam-policy-binding "gs://$BUCKET" \
  --member "serviceAccount:$RUNTIME_SA" --role roles/storage.objectAdmin >/dev/null

say "4/8 관리자 첫 비밀번호"
if ! gcloud secrets describe "$SECRET_NAME" >/dev/null 2>&1; then
  while :; do
    read -r -s -p "관리자 첫 비밀번호 (영문+숫자 12자 이상, 화면에 안 보임): " PW1; echo
    read -r -s -p "한 번 더 입력: " PW2; echo
    if [ "$PW1" != "$PW2" ]; then echo "두 번 입력한 값이 달라요. 다시 입력해 주세요."; continue; fi
    if [ "${#PW1}" -lt 12 ] || ! [[ "$PW1" =~ [A-Za-z] ]] || ! [[ "$PW1" =~ [0-9] ]]; then
      echo "12자 이상, 영문과 숫자를 섞어 주세요."; continue
    fi
    break
  done
  printf '%s' "$PW1" | gcloud secrets create "$SECRET_NAME" --replication-policy automatic --data-file=-
  unset PW1 PW2
else
  echo "이미 저장되어 있어 건너뜁니다(첫 비밀번호는 처음 한 번만 쓰입니다)."
fi
gcloud secrets add-iam-policy-binding "$SECRET_NAME" \
  --member "serviceAccount:$RUNTIME_SA" --role roles/secretmanager.secretAccessor >/dev/null

say "5/8 빌드 권한"
NUM="$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')"
gcloud projects add-iam-policy-binding "$PROJECT" \
  --member "serviceAccount:${NUM}-compute@developer.gserviceaccount.com" \
  --role roles/run.builder --condition=None >/dev/null

say "6/8 서버 만들고 올리기 (5~10분)"
( cd "$APP_DIR" && gcloud run deploy "$SERVICE" \
    --source . \
    --region "$REGION" \
    --execution-environment gen2 \
    --service-account "$RUNTIME_SA" \
    --allow-unauthenticated \
    --max-instances 1 --min-instances 0 \
    --no-cpu-throttling --cpu 1 --memory 512Mi --concurrency 40 \
    --timeout 300 \
    --add-volume "name=data,type=cloud-storage,bucket=$BUCKET" \
    --add-volume-mount "volume=data,mount-path=/mnt/gcs" \
    --set-env-vars "CG_CLOUD=1,PUBLIC_URL=$PUBLIC_URL,CG_DATA_DIR=/data,CG_GCS_DIR=/mnt/gcs,LITESTREAM_BUCKET=$BUCKET" \
    --set-secrets "ADMIN_INITIAL_PASSWORD=${SECRET_NAME}:latest" \
    --quiet )

say "7/8 사이트 주소 연결 (Firebase Hosting)"
TMPDIR_FB="$(mktemp -d)"
cp -r "$APP_DIR/cloud" "$TMPDIR_FB/cloud"
jq --arg s "$SERVICE" --arg r "$REGION" --arg site "$SITE_VAR" \
  '.hosting.rewrites[0].run.serviceId=$s | .hosting.rewrites[0].run.region=$r
   | (if $site != "" then .hosting.site=$site else . end)' \
  "$APP_DIR/firebase.json" > "$TMPDIR_FB/firebase.json"
FB=(npx --yes "firebase-tools@${FIREBASE_TOOLS_VERSION}")
if ! (cd "$TMPDIR_FB" && "${FB[@]}" projects:list --non-interactive >/dev/null 2>&1); then
  echo "Firebase 로그인이 한 번 필요합니다. 아래에 나오는 주소를 열어 같은 Google 계정으로 허용한 뒤, 받은 코드를 붙여 넣으세요."
  (cd "$TMPDIR_FB" && "${FB[@]}" login --no-localhost)
fi
(cd "$TMPDIR_FB" && "${FB[@]}" deploy --only hosting --project "$PROJECT" --non-interactive)
rm -rf "$TMPDIR_FB"

say "8/8 접속 확인"
for path in / /admin; do
  ok=""
  for i in 1 2 3 4 5 6; do
    code="$(curl -s -o /dev/null -w '%{http_code}' "$PUBLIC_URL$path" || true)"
    echo "$PUBLIC_URL$path → $code"
    if [ "$code" = "200" ] || [ "$code" = "302" ]; then ok=1; break; fi
    sleep 10
  done
  [ -n "$ok" ] || fail "$PUBLIC_URL$path 에 접속하지 못했습니다. 이 화면을 캡처해 보내 주세요."
done

printf '\n\033[1;32m✅ 배포 완료: %s/admin 에서 관리자 첫 비밀번호로 로그인한 뒤 비밀번호를 바꾸세요.\033[0m\n' "$PUBLIC_URL"
