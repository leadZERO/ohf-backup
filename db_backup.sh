#!/bin/sh
# Pre-backup hook: dump InfluxDB and MariaDB into $DB_BACKUP_ROOT, validate the
# new dump, and only then keep the newest $DB_BACKUP_KEEP dumps of each
# (default 7). A failed or invalid dump keeps every older dump and reports a
# failure to the Healthchecks.io check "dump-validation" (HomeLab DP15, ADR 5).

set -o pipefail

if [ -e .env ]; then
    #set -x
    . ./.env
fi

DB_BACKUP_KEEP="${DB_BACKUP_KEEP:-7}"
ROTATE="$(dirname "$0")/rotate_dumps.sh"
[ -x "$ROTATE" ] || ROTATE=/usr/local/bin/rotate_dumps.sh
VALIDATE="$(dirname "$0")/validate_dump.sh"
[ -x "$VALIDATE" ] || VALIDATE=/usr/local/bin/validate_dump.sh
failures=""

# validate <engine> <dir> <root>: rotate if the new dump is good, else keep all.
validateAndRotate() {
    if why=$("$VALIDATE" "$1" "$2" "$3"); then
        echo "... ${1} dump valid: ${why}; rotating"
        "$ROTATE" "$3" "$DB_BACKUP_KEEP"
        rm -f "$3/.allow-shrink"
    else
        echo "... ${1} dump INVALID: ${why}; keeping every older dump"
        # Move it out of the rotation and out of the next run's size comparison; kept for inspection.
        mv "$2" "$(dirname "$2")/invalid-$(basename "$2")" 2>/dev/null
        failures="${failures} ${1}"
    fi
}

hcPing() {  # hcPing <slug> <0|fail>; the ping key is mounted by bart-containers
    key=$(cat /run/secrets/hc_ping_key 2>/dev/null) || { echo "... hc: no ping key"; return 0; }
    curl -fsS -m 10 --retry 5 -o /dev/null "https://hc-ping.com/${key}/$1/$2" || echo "... hc: ping failed"
}

isSet() {
    if [ -n "$1" ]; then echo "set"; else echo "MISSING"; fi
}

dateStr=`date -u +%FT%TZ00:00`
echo "Running DB Backup at ${dateStr}..."

if [ -n "$INFLUX_HOST" ] && [ -n "$INFLUX_ORG" ] && [ -n "$INFLUX_TOKEN" ] && [ -n "$DB_BACKUP_ROOT" ]; then
    if ! influx ping >/dev/null 2>&1; then
        echo "... Failed to ping Influx server at ${INFLUX_HOST}, skipping Influx backup."
        failures="${failures} influx"
    else
        backupDest=$DB_BACKUP_ROOT/influx/${dateStr}
        mkdir -p "$backupDest"
        echo "... Influx backup to ${backupDest}"
        influx backup $INFLUX_BACKUP_EXTRA_OPTS "$backupDest" > "${backupDest}.log" 2>&1
        backupRc=$?

        if [ $backupRc -eq 0 ]; then
            validateAndRotate influx "$backupDest" "$DB_BACKUP_ROOT/influx"
        else
            echo "... Influx backup failed with status ${backupRc}, see ${backupDest}.log"
            failures="${failures} influx"
            rm -rf "$backupDest"
        fi
    fi
else
    echo "... Influx backup skipped, missing config (INFLUX_HOST: $(isSet "$INFLUX_HOST"), INFLUX_ORG: $(isSet "$INFLUX_ORG"), INFLUX_TOKEN: $(isSet "$INFLUX_TOKEN"), DB_BACKUP_ROOT: $(isSet "$DB_BACKUP_ROOT"))"
    failures="${failures} influx"
fi

if [ -n "$MARIADB_USER" ] && [ -n "$MARIADB_PASS" ] && [ -n "$MARIADB_SERVER" ] && [ -n "$DB_BACKUP_ROOT" ]; then
    # Pass the password through the environment, not argv, so it stays out of `ps`.
    export MYSQL_PWD="$MARIADB_PASS"

    if ! mariadb-admin -u "$MARIADB_USER" -h "$MARIADB_SERVER" ping >/dev/null 2>&1; then
        echo "... Failed to ping MariaDB server at ${MARIADB_SERVER}, skipping MariaDB backup."
        failures="${failures} mariadb"
    else
        backupDest=$DB_BACKUP_ROOT/mariadb/${dateStr}
        mkdir -p "$backupDest"
        echo "... MariaDB backup to ${backupDest}"
        # --single-transaction gives a consistent InnoDB snapshot without locking.
        # --rsyncable keeps unchanged parts of the dump byte-identical from day
        # to day, so restic can deduplicate them instead of uploading it all.
        mariadb-dump -u "$MARIADB_USER" -h "$MARIADB_SERVER" --all-databases --single-transaction --skip-lock-tables 2>"${backupDest}.log" \
            | gzip --rsyncable > "$backupDest/db.sql.gz"
        backupRc=$?

        if [ $backupRc -eq 0 ]; then
            validateAndRotate mariadb "$backupDest" "$DB_BACKUP_ROOT/mariadb"
        else
            echo "... MariaDB backup failed with status ${backupRc}, see ${backupDest}.log"
            failures="${failures} mariadb"
            rm -rf "$backupDest"
        fi
    fi
    unset MYSQL_PWD
else
    echo "... MariaDB backup skipped, missing config (MARIADB_USER: $(isSet "$MARIADB_USER"), MARIADB_PASS: $(isSet "$MARIADB_PASS"), MARIADB_SERVER: $(isSet "$MARIADB_SERVER"), DB_BACKUP_ROOT: $(isSet "$DB_BACKUP_ROOT"))"
    failures="${failures} mariadb"
fi

if [ -z "$failures" ]; then
    echo "... dumps OK"
    hcPing dump-validation 0
else
    echo "... dump problems:${failures}"
    hcPing dump-validation fail
fi
