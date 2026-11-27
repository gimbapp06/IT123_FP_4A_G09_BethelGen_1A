#!/bin/bash
#
# bethelgen-logsummary.sh
# Purpose : Extract important events for one day from the BethelGen
#           application log (errors and warnings), the application's
#           audit log (failed logins and lockouts) and the system login
#           log (failed SSH and sudo logins) into one dated report file.
# Authors : Apin, Kimberly N. (BSIT 4A, Group 9, BethelGen)
# Usage   : sudo bethelgen-logsummary.sh [DATE]
#           bethelgen-logsummary.sh --help
# Needs   : /etc/bethelgen/db-pw.conf (owner root, mode 600) for DB_NAME.
# AI use  : Written with the help of Claude (Anthropic), an AI assistant.
#           AI-assisted lines: the entire file (line 1 to the last line).
#           Every line was reviewed and is understood by the authors.
#

# ---- Settings ----
LARAVEL_LOG="/var/www/bethelgen/storage/logs/laravel.log"
AUTH_LOG="/var/log/auth.log"
CONF_FILE="/etc/bethelgen/db-pw.conf"
REPORT_DIR="/root/bethelgen-reports"
MAX_LINES=20

usage() {
    cat <<EOF
Usage: sudo $(basename "$0") [DATE]
       $(basename "$0") --help

Summarizes the important events of one day into a dated report:
  - errors and warnings from the Laravel log ($LARAVEL_LOG)
  - failed logins and lockouts from the portal's audit_logs table
  - failed SSH and sudo logins from the system log ($AUTH_LOG)
The report is shown on screen and saved in $REPORT_DIR.

Arguments:
  DATE          the day to summarize, as YYYY-MM-DD (default: today)

Options:
  --help        show this message and exit

Exit status:
  0 success, 1 wrong usage, 2 not root, 3 missing prerequisite,
  4 a log could not be read or the report could not be saved

Examples:
  sudo $(basename "$0")
  sudo $(basename "$0") 2026-11-26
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
    DAY="$1"
else
    DAY=$(date +%F)
fi
echo "$DAY" | grep -qE '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' || fail 1 "DATE must look like YYYY-MM-DD, for example 2026-11-26."
date -d "$DAY" > /dev/null 2>&1 || fail 1 "$DAY is not a real date."

for CMD in grep mariadb; do
    command -v "$CMD" > /dev/null || fail 3 "the $CMD command is required."
done
[ -f "$CONF_FILE" ] || fail 3 "password file not found: $CONF_FILE"
[ "$(stat -c %U "$CONF_FILE")" = "root" ] || fail 3 "$CONF_FILE must be owned by root."
[ "$(stat -c %a "$CONF_FILE")" = "600" ] || fail 3 "$CONF_FILE must have permissions 600."
DB_NAME=$(grep '^DB_NAME=' "$CONF_FILE" | cut -d= -f2-)
[ -n "$DB_NAME" ] || fail 3 "DB_NAME is not set in $CONF_FILE"

mkdir -p "$REPORT_DIR" || fail 4 "cannot create $REPORT_DIR"
chmod 700 "$REPORT_DIR"
REPORT="$REPORT_DIR/bethelgen-logsummary-$DAY-made-$(date +%F_%H%M%S).txt"

WORK=$(mktemp -d) || fail 4 "cannot create a temporary folder."
trap 'rm -rf "$WORK"' EXIT

# ---- 1. Laravel log: first line of each error or warning ----
if [ -f "$LARAVEL_LOG" ]; then
    grep -E "^\[$DAY [0-9:]+\] [a-z]+\.(EMERGENCY|ALERT|CRITICAL|ERROR|WARNING):" "$LARAVEL_LOG" \
        | cut -c1-200 > "$WORK/laravel.txt"
else
    : > "$WORK/laravel.txt"
fi

# ---- 2. Audit log table: failed logins and lockouts ----
mariadb -N -B "$DB_NAME" -e "SELECT created_at, action, IFNULL(ip_address,'-'), description
    FROM audit_logs
    WHERE DATE(created_at) = '$DAY'
      AND (status = 'failed' OR action LIKE '%fail%' OR action LIKE '%lock%')
    ORDER BY created_at;" | sed 's/\t/ | /g' > "$WORK/audit.txt" \
    || fail 4 "cannot read the audit_logs table."

# ---- 3. System login log: failed SSH and sudo logins ----
if [ -f "$AUTH_LOG" ]; then
    grep -E "^$DAY" "$AUTH_LOG" \
        | grep -E 'Failed password|authentication failure|Invalid user' \
        | grep -v 'COMMAND=' > "$WORK/auth.txt"
else
    : > "$WORK/auth.txt"
fi

# ---- Count ----
LARAVEL_ERRORS=$(grep -cE '\.(EMERGENCY|ALERT|CRITICAL|ERROR):' "$WORK/laravel.txt")
LARAVEL_WARNINGS=$(grep -c '\.WARNING:' "$WORK/laravel.txt")
FAILED_LOGINS=$(grep -c 'auth.login.failed' "$WORK/audit.txt")
LOCKOUTS=$(grep -ci 'lock' "$WORK/audit.txt")
SSH_FAILS=$(grep -c 'sshd.*Failed password' "$WORK/auth.txt")
SUDO_FAILS=$(grep -c 'sudo.*authentication failure' "$WORK/auth.txt")

# ---- Write the report ----
{
    echo "=============================================="
    echo " BethelGen Log Summary for $DAY"
    echo "=============================================="
    echo "Server : $(hostname)"
    echo "Made   : $(date '+%F %T')"
    echo
    echo "---- Summary ----"
    echo "Application errors          : $LARAVEL_ERRORS"
    echo "Application warnings        : $LARAVEL_WARNINGS"
    echo "Failed portal logins        : $FAILED_LOGINS"
    echo "Account lockouts            : $LOCKOUTS"
    echo "Failed SSH logins (system)  : $SSH_FAILS"
    echo "Failed sudo logins (system) : $SUDO_FAILS"
    for SECTION in laravel audit auth; do
        echo
        case "$SECTION" in
            laravel) echo "---- Application errors and warnings ($LARAVEL_LOG) ----" ;;
            audit)   echo "---- Failed logins and lockouts (audit_logs table) ----" ;;
            auth)    echo "---- Failed system logins ($AUTH_LOG) ----" ;;
        esac
        if [ -s "$WORK/$SECTION.txt" ]; then
            echo "(latest $MAX_LINES at most)"
            tail -n "$MAX_LINES" "$WORK/$SECTION.txt"
        else
            echo "None."
        fi
    done
} > "$REPORT" || fail 4 "cannot write $REPORT"
chmod 600 "$REPORT"

cat "$REPORT"
echo
echo "Report saved: $REPORT"
exit 0
