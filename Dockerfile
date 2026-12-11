FROM --platform=amd64 ghcr.io/lobaro/restic-backup-docker:v1.3.2

LABEL org.opencontainers.image.source=https://github.com/leadzero/ohf-backup
LABEL org.opencontainers.image.description="Restic backup + Influx/MariaDB backup"

ADD https://download.influxdata.com/influxdb/releases/influxdb2-client-2.7.5-linux-amd64.tar.gz /
RUN tar zxvf /influxdb2-client-2.7.5-linux-amd64.tar.gz && mv influx /bin/influx && chmod u+x /bin/influx
# One restic version everywhere (HomeLab #19): replace the base image's 0.16 with
# 0.19.1, checksum-verified. 0.19 needs the S3 endpoint for B2 (new B2 keys
# are refused by its native backend), so RESTIC_REPOSITORY must be s3:...
ARG RESTIC_VERSION=0.19.1
RUN set -e; p="$(command -v restic)"; cd /tmp; \
    base="https://github.com/restic/restic/releases/download/v${RESTIC_VERSION}"; \
    wget -q "$base/restic_${RESTIC_VERSION}_linux_amd64.bz2" "$base/SHA256SUMS"; \
    grep " restic_${RESTIC_VERSION}_linux_amd64.bz2\$" SHA256SUMS | sha256sum -c -; \
    bunzip2 "restic_${RESTIC_VERSION}_linux_amd64.bz2"; \
    install -m 755 "restic_${RESTIC_VERSION}_linux_amd64" "$p"; rm -f /tmp/restic* /tmp/SHA256SUMS; \
    restic version | grep -q " ${RESTIC_VERSION} "

# GNU gzip for --rsyncable (busybox gzip lacks it)
RUN apk add --update --no-cache mariadb-client gzip

ENV DB_BACKUP_ROOT="/data/db_backup"
ENV DB_BACKUP_KEEP="7"

ENV INFLUX_HOST=""
ENV INFLUX_ORG=""
ENV INFLUX_TOKEN=""
ENV INFLUX_BACKUP_EXTRA_OPTS=""


ENV MARIADB_USER=""
ENV MARIADB_PASS=""
ENV MARIADB_SERVER=""

COPY db_backup.sh /hooks/pre-backup.sh
COPY rotate_dumps.sh validate_dump.sh /usr/local/bin/
