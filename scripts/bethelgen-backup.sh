#!/bin/bash
#
# bethelgen-backup.sh
# Purpose : Back up the BethelGen portal. Dump the database, then archive
#           and compress it with the application files and uploaded
#           documents into one dated .tar.gz, and verify that the archive
#           is complete and readable.
# Authors : Apin, Kimberly N. (BSIT 4A, Group 9, BethelGen)
# Usage   : sudo bethelgen-backup.sh [DESTINATION]
#           bethelgen-backup.sh --help
# Needs   : /etc/bethelgen/db-pw.conf (owner root, mode 600) for DB_NAME.
# AI use  : Written with the help of Claude (Anthropic), an AI assistant.
#           AI-assisted lines: the entire file (line 1 to the last line).
#           Every line was reviewed and is understood by the authors.
#

# ---- Settings ----
APP_PARENT="/var/www"
APP_NAME="bethelgen"
CONF_FILE="/etc/bethelgen/db-pw.conf"
DEFAULT_DEST="/backup/bethelgen"

usage() {
    cat <<EOF
Usage: sudo $(basename "$0") [DESTINATION]
       $(basename "$0") --help

Backs up the BethelGen portal: the database, the application files and the
uploaded documents, into one dated .tar.gz file, then verifies it.

Arguments:
  DESTINATION   folder for the backup file (default: $DEFAULT_DEST)

Options:
  --help        show this message and exit

Exit status:
  0 success, 1 wrong usage, 2 not root, 3 missing prerequisite,
  4 the backup could not be made, 5 the backup failed verification

Examples:
  sudo $(basename "$0")
  sudo $(basename "$0") /backup/bethelgen
EOF
}

fail() {
    echo "FAILURE: $2" >&2
    exit "$1"
}

# ---- Check what the script needs, before doing any work ----
if [ "$1" = "--help" ]; then
    usage
    exit 0
fi
if [ $# -gt 1 ]; then
    usage >&2
    exit 1
fi
if [ "$(id -u)" -ne 0 ]; then
    fail 2 "run this script as root (use sudo)."
fi

if [ $# -eq 1 ]; then
    DEST="$1"
else
    DEST="$DEFAULT_DEST"
fi

for CMD in mysqldump tar grep; do
    command -v "$CMD" > /dev/null || fail 3 "the $CMD command is required."
done
[ -d "$APP_PARENT/$APP_NAME" ] || fail 3 "application folder not found: $APP_PARENT/$APP_NAME"
[ -f "$CONF_FILE" ] || fail 3 "password file not found: $CONF_FILE"
[ "$(stat -c %U "$CONF_FILE")" = "root" ] || fail 3 "$CONF_FILE must be owned by root."
[ "$(stat -c %a "$CONF_FILE")" = "600" ] || fail 3 "$CONF_FILE must have permissions 600."

DB_NAME=$(grep '^DB_NAME=' "$CONF_FILE" | cut -d= -f2-)
[ -n "$DB_NAME" ] || fail 3 "DB_NAME is not set in $CONF_FILE"

# ---- Prepare ----
mkdir -p "$DEST" || fail 4 "cannot create the backup folder $DEST"
chmod 700 "$DEST"

STAMP=$(date +%F_%H%M%S)
ARCHIVE="$DEST/bethelgen-backup-$STAMP.tar.gz"

WORK=$(mktemp -d) || fail 4 "cannot create a temporary folder."
trap 'rm -rf "$WORK"' EXIT

# ---- 1. Database dump ----
echo "==> 1/4 Dumping database $DB_NAME"
mysqldump --single-transaction --skip-dump-date "$DB_NAME" > "$WORK/database.sql" \
    || fail 4 "the database dump failed."
TABLES=$(grep -c '^CREATE TABLE' "$WORK/database.sql")
echo "Dumped $TABLES tables."

# ---- 2. Archive and compress ----
echo "==> 2/4 Archiving application files, uploads and database dump"
if ! tar -czf "$ARCHIVE" -C "$APP_PARENT" "$APP_NAME" -C "$WORK" database.sql; then
    rm -f "$ARCHIVE"
    fail 4 "archiving failed."
fi
chmod 600 "$ARCHIVE"

# ---- 3. Verify ----
echo "==> 3/4 Verifying the archive"
tar -tzf "$ARCHIVE" > "$WORK/members.txt" || fail 5 "the archive is not readable."
grep -qx 'database.sql' "$WORK/members.txt" || fail 5 "the database dump is missing from the archive."
grep -qx "$APP_NAME/.env" "$WORK/members.txt" || fail 5 "the application files are missing from the archive."
(cd "$APP_PARENT" && tar -dzf "$ARCHIVE" "$APP_NAME") \
    || fail 5 "the application files in the archive do not match the disk."
(cd "$WORK" && tar -dzf "$ARCHIVE" database.sql) \
    || fail 5 "the database dump in the archive does not match."
echo "Archive is readable, complete, and matches the originals (tar -dzf)."

# ---- 4. Report ----
echo "==> 4/4 Done"
SIZE=$(du -h "$ARCHIVE" | cut -f1)
COUNT=$(wc -l < "$WORK/members.txt")
echo
echo "SUCCESS: backup created and verified."
echo "File    : $ARCHIVE"
echo "Size    : $SIZE"
echo "Members : $COUNT"
exit 0
