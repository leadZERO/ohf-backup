#!/bin/sh
# Keep the newest N dump directories under a root, delete the rest.
#
# Usage: rotate_dumps.sh [--dry-run] <root> [keep]
#   root  directory holding one sub-directory per dump, named by an ISO-8601
#         timestamp (so lexical order == chronological order)
#   keep  how many of the newest dumps to keep (default: $DB_BACKUP_KEEP or 7)
#
# Counting dumps instead of using file ages means a run of failed backups can
# never age out the last good ones.

set -eu

dryRun=0
if [ "${1:-}" = "--dry-run" ]; then
    dryRun=1
    shift
fi

root="${1:?usage: rotate_dumps.sh [--dry-run] <root> [keep]}"
keep="${2:-${DB_BACKUP_KEEP:-7}}"

case "$keep" in
    ''|*[!0-9]*) echo "... rotate: keep must be a whole number, got '${keep}'" >&2; exit 2 ;;
esac
if [ "$keep" -lt 1 ]; then
    echo "... rotate: refusing to keep fewer than 1 dump" >&2
    exit 2
fi

if [ ! -d "$root" ]; then
    echo "... rotate: ${root} does not exist, nothing to do"
    exit 0
fi

# Dump directories start with a year (20xx-...). Anything else is left alone.
dumps=$(find "$root" -mindepth 1 -maxdepth 1 -type d -name '20*' | sort)
total=$(printf '%s\n' "$dumps" | grep -c . || true)

if [ "$total" -le "$keep" ]; then
    echo "... rotate: ${total} dump(s) in ${root}, keeping all (limit ${keep})"
    exit 0
fi

remove=$((total - keep))
echo "... rotate: ${total} dump(s) in ${root}, removing the oldest ${remove} (keeping ${keep})"

printf '%s\n' "$dumps" | head -n "$remove" | while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    if [ "$dryRun" -eq 1 ]; then
        echo "    would delete ${dir}"
    else
        echo "    deleting ${dir}"
        rm -rf -- "$dir" "${dir}.log"
    fi
done
