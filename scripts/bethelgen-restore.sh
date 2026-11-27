#!/bin/bash
#
# bethelgen-restore.sh
# Purpose : Restore the BethelGen portal's application files and database
#           from a backup chosen by the user, then confirm that the
#           restored data matches the backup.
# Authors : Apin, Kimberly N. (BSIT 4A, Group 9, BethelGen)
# Usage   : sudo bethelgen-restore.sh [BACKUP_FILE]
#           bethelgen-restore.sh --help
# Needs   : /etc/bethelgen/db-pw.conf (owner root, mode 600) for DB_NAME,
#           and a backup made by bethelgen-backup.sh.
# AI use  : Written with the help of Claude (Anthropic), an AI assistant.
#           AI-assisted lines: the entire file (line 1 to the last line).
#           Every line was reviewed and is understood by the authors.
#

# ---- Settings ----
APP_PARENT="/var/www"
APP_NAME="bethelgen"
CONF_FILE="/etc/bethelgen/db-pw.conf"
BACKUP_DIR="/backup/bethelgen"
CHECK_TABLES="users products applications documents audit_logs"

usage() {
    cat <<EOF
Usage: sudo $(basename "$0") [BACKUP_FILE]
       $(basename "$0") --help

Restores the BethelGen application files and database from a backup made
by bethelgen-backup.sh, then confirms the restored data matches the backup.
Without BACKUP_FILE, it lists the backups in $BACKUP_DIR and asks which one
to restore. It always asks you to type YES before changing anything.

Options:
  --help        show this message and exit

Exit status:
  0 success, 1 wrong usage or cancelled, 2 not root, 3 missing prerequisite
  or bad backup, 4 a restore step failed, 5 the restored data does not match

Examples:
  sudo $(basename "$0")
  sudo $(basename "$0") /backup/bethelgen/bethelgen-backup-2026-11-26_192057.tar.gz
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

for CMD in mariadb mysqldump tar diff curl; do
    command -v "$CMD" > /dev/null || fail 3 "the $CMD command is required."
done
[ -f "$CONF_FILE" ] || fail 3 "password file not found: $CONF_FILE"
[ "$(stat -c %U "$CONF_FILE")" = "root" ] || fail 3 "$CONF_FILE must be owned by root."
[ "$(stat -c %a "$CONF_FILE")" = "600" ] || fail 3 "$CONF_FILE must have permissions 600."
DB_NAME=$(grep '^DB_NAME=' "$CONF_FILE" | cut -d= -f2-)
[ -n "$DB_NAME" ] || fail 3 "DB_NAME is not set in $CONF_FILE"

WORK=$(mktemp -d) || fail 4 "cannot create a temporary folder."
# When the script ends for any reason: delete the temp folder and make sure Apache runs
trap 'rm -rf "$WORK"; systemctl start apache2 > /dev/null 2>&1' EXIT

# ---- Choose the backup ----
if [ $# -eq 1 ]; then
    ARCHIVE=$(readlink -f "$1")
else
    ls -1 "$BACKUP_DIR"/bethelgen-backup-*.tar.gz > "$WORK/list.txt" 2> /dev/null \
        || fail 3 "no backups found in $BACKUP_DIR"
    echo "Available backups:"
    N=0
    while read -r FILE; do
        N=$((N + 1))
        echo "  $N) $(basename "$FILE")"
    done < "$WORK/list.txt"
    read -r -p "Number of the backup to restore: " CHOICE
    echo "$CHOICE" | grep -qE '^[0-9]+$' || fail 1 "please enter a number from the list."
    if [ "$CHOICE" -lt 1 ] || [ "$CHOICE" -gt "$N" ]; then
        fail 1 "there is no backup number $CHOICE."
    fi
    ARCHIVE=$(sed -n "${CHOICE}p" "$WORK/list.txt")
fi
[ -f "$ARCHIVE" ] || fail 3 "backup file not found: $ARCHIVE"

# ---- 1. Check the backup ----
echo "==> 1/6 Checking the backup $(basename "$ARCHIVE")"
tar -tzf "$ARCHIVE" > "$WORK/members.txt" || fail 3 "the backup is damaged or not a .tar.gz file."
grep -qx 'database.sql' "$WORK/members.txt" || fail 3 "not a BethelGen backup (no database.sql inside)."
grep -qx "$APP_NAME/.env" "$WORK/members.txt" || fail 3 "not a BethelGen backup (no application files inside)."
echo "The backup is readable and complete."

read -r -p "This REPLACES the current application files and database. Type YES to continue: " ANSWER
[ "$ANSWER" = "YES" ] || fail 1 "restore cancelled by the user. Nothing was changed."

# ---- 2. Stop the web server ----
echo "==> 2/6 Stopping Apache so no one changes data during the restore"
systemctl stop apache2 || fail 4 "could not stop Apache."

# ---- 3. Application files ----
echo "==> 3/6 Restoring application files to $APP_PARENT/$APP_NAME"
rm -rf "$APP_PARENT/$APP_NAME"
(cd "$APP_PARENT" && tar -xzf "$ARCHIVE" "$APP_NAME") || fail 4 "could not extract the application files."

# ---- 4. Database ----
echo "==> 4/6 Restoring database $DB_NAME"
tar -xzf "$ARCHIVE" -C "$WORK" database.sql || fail 4 "could not extract the database dump."
mariadb -e "DROP DATABASE IF EXISTS $DB_NAME; CREATE DATABASE $DB_NAME CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;" \
    || fail 4 "could not recreate the database."
mariadb "$DB_NAME" < "$WORK/database.sql" || fail 4 "could not load the database dump."

# ---- 5. Confirm the restored data matches the backup ----
echo "==> 5/6 Confirming the restored data matches the backup"
(cd "$APP_PARENT" && tar -dzf "$ARCHIVE" "$APP_NAME") || fail 5 "the restored files do not match the backup."
echo "Files    : match the backup (tar -dzf)"
mysqldump --single-transaction --skip-dump-date "$DB_NAME" > "$WORK/after.sql" \
    || fail 5 "could not read the restored database."
diff -q "$WORK/database.sql" "$WORK/after.sql" > /dev/null \
    || fail 5 "the restored database does not match the backup."
echo "Database : matches the backup (diff of the two database dumps)"
for TABLE in $CHECK_TABLES; do
    ROWS=$(mariadb -N -e "SELECT COUNT(*) FROM $DB_NAME.$TABLE" 2> /dev/null)
    echo "           $TABLE: $ROWS rows"
done

# ---- 6. Start the web server and check the portal ----
echo "==> 6/6 Starting Apache and checking the portal"
systemctl start apache2 || fail 4 "Apache did not start."
HTTP_CODE=$(curl -s -o /dev/null -w '%{http_code}' http://localhost/)
[ "$HTTP_CODE" = "200" ] || fail 5 "the portal answered HTTP $HTTP_CODE after the restore."
echo "Portal   : HTTP 200"

echo
echo "SUCCESS: restored from $(basename "$ARCHIVE") and verified."
exit 0
