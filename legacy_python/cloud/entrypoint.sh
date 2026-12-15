#!/bin/sh
# v4.7.0 Cloud Run 시작 스크립트
# 1) Cloud Storage 볼륨(/mnt/gcs)의 uploads·backups·export·games_extra·pin.key 를 데이터 폴더(/data)에 연결
# 2) Litestream: 복제본이 있으면 DB 를 먼저 되살리고(restore), 앱을 복제(replicate) 아래에서 실행
# 학생 데이터를 지우지 않는다 — 데이터 폴더의 하위 폴더는 비어 있을 때만 연결로 바꾼다.
set -eu
DATA="${CG_DATA_DIR:-/data}"
GCS="${CG_GCS_DIR:-}"
mkdir -p "$DATA"

if [ -n "$GCS" ] && [ -d "$GCS" ]; then
  for d in uploads backups export games_extra; do
    mkdir -p "$GCS/$d"
    if [ -L "$DATA/$d" ]; then continue; fi
    if [ -d "$DATA/$d" ]; then rmdir "$DATA/$d" 2>/dev/null || { echo "경고: $DATA/$d 가 비어 있지 않아 연결하지 않음"; continue; }; fi
    ln -s "$GCS/$d" "$DATA/$d"
  done
  if [ ! -e "$DATA/pin.key" ] && [ ! -L "$DATA/pin.key" ]; then ln -s "$GCS/pin.key" "$DATA/pin.key"; fi
else
  echo "경고: Cloud Storage 볼륨($GCS)이 없어 업로드·백업이 컨테이너가 꺼지면 사라집니다."
fi

APP="python -m app.main"
if [ -n "${LITESTREAM_BUCKET:-}" ]; then
  litestream restore -config /etc/litestream.yml -if-db-not-exists -if-replica-exists "$DATA/christmas.db"
  exec litestream replicate -config /etc/litestream.yml -exec "$APP"
fi
echo "경고: LITESTREAM_BUCKET 이 없어 DB 를 복제하지 않습니다(컨테이너가 꺼지면 기록이 사라짐)."
exec $APP
