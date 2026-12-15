# v4.7.0 인터넷 사이트(Google Cloud Run) 컨테이너. 학원 PC 의 ChristmasGame.exe 와는 상관없다(로컬 모드는 그대로).
# 데이터: SQLite 는 컨테이너 디스크(/data) + Litestream 으로 Cloud Storage 에 실시간 복제,
#         업로드·백업·내보내기·pin.key 는 Cloud Storage 볼륨(/mnt/gcs)에 둔다(cloud/entrypoint.sh).
FROM python:3.13-slim-bookworm

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ARG LITESTREAM_VERSION=0.3.13
ARG LITESTREAM_SHA256=eb75a3de5cab03875cdae9f5f539e6aedadd66607003d9b1e7a9077948818ba0

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    CG_CLOUD=1 \
    CG_DATA_DIR=/data \
    CG_GCS_DIR=/mnt/gcs \
    PORT=8080

# Litestream(버전·체크섬 고정)
ADD https://github.com/benbjohnson/litestream/releases/download/v${LITESTREAM_VERSION}/litestream-v${LITESTREAM_VERSION}-linux-amd64.tar.gz /tmp/litestream.tgz
RUN echo "${LITESTREAM_SHA256}  /tmp/litestream.tgz" | sha256sum -c - \
 && tar -xzf /tmp/litestream.tgz -C /usr/local/bin litestream \
 && rm /tmp/litestream.tgz \
 && litestream version

WORKDIR /app
COPY requirements-cloud.txt .
RUN pip install --no-cache-dir -r requirements-cloud.txt

COPY app ./app
COPY static ./static
COPY games ./games
COPY cloud/litestream.yml /etc/litestream.yml
COPY cloud/entrypoint.sh /usr/local/bin/cg-entrypoint
# Cloud Storage 볼륨(gcsfuse)은 기본 권한으로 root 에서만 확실히 쓸 수 있어 root 로 실행한다(Cloud Run 샌드박스 안).
RUN chmod 0755 /usr/local/bin/cg-entrypoint \
 && mkdir -p /data /mnt/gcs
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/cg-entrypoint"]
