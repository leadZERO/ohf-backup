#!/bin/sh
# Validate the newest dump before rotation deletes older ones (HomeLab DP15).
#
# Usage: validate_dump.sh <mariadb|influx> <new dump dir> <dump root>
# Exit 0 when the new dump is usable, 1 otherwise, with the reason on stdout.
#   - not empty
#   - an engine check: MariaDB's gzip is intact and ends with "-- Dump completed";
#     Influx's backup has a manifest
#   - at least half the size of the previous dump, unless <dump root>/.allow-shrink
#     exists (a one-run override: db_backup.sh deletes it after a successful run)

set -u
engine="$1"; new="$2"; root="$3"

size() { du -sk "$1" 2>/dev/null | cut -f1; }

newSize=$(size "$new"); newSize=${newSize:-0}
if [ "$newSize" -le 4 ]; then echo "empty (${newSize} KiB)"; exit 1; fi

case "$engine" in
    mariadb)
        f="$new/db.sql.gz"
        [ -s "$f" ] || { echo "db.sql.gz missing or empty"; exit 1; }
        gzip -t "$f" 2>/dev/null || { echo "db.sql.gz is not a valid gzip file"; exit 1; }
        gzip -dc "$f" | tail -c 2048 | grep -q -- '-- Dump completed' \
            || { echo "dump does not end with '-- Dump completed'"; exit 1; } ;;
    influx)
        ls "$new"/*.manifest >/dev/null 2>&1 || { echo "no .manifest in the Influx backup"; exit 1; } ;;
    *) echo "unknown engine ${engine}"; exit 1 ;;
esac

prev=$(find "$root" -mindepth 1 -maxdepth 1 -type d -name '20*' | sort | grep -vxF "$new" | tail -n 1)
if [ -n "$prev" ]; then
    prevSize=$(size "$prev"); prevSize=${prevSize:-0}
    if [ $((newSize * 2)) -lt "$prevSize" ]; then
        if [ -e "$root/.allow-shrink" ]; then
            echo "shrank from ${prevSize} to ${newSize} KiB, allowed by .allow-shrink"
        else
            echo "shrank from ${prevSize} to ${newSize} KiB, more than half; touch ${root}/.allow-shrink to accept once"
            exit 1
        fi
    fi
fi
echo "ok (${newSize} KiB)"
exit 0
