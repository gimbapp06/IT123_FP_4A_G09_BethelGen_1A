#!/bin/bash
#
# bethelgen-health.sh
# Purpose : Report the health of the BethelGen server in one readable
#           report: CPU load, memory use, disk use, whether the services
#           the portal needs are running, and whether the portal answers.
#           The report is shown on screen and saved as a dated file.
# Authors : Apin, Kimberly N. (BSIT 4A, Group 9, BethelGen)
# Usage   : sudo bethelgen-health.sh
#           bethelgen-health.sh --help
# AI use  : Written with the help of Claude (Anthropic), an AI assistant.
#           AI-assisted lines: the entire file (line 1 to the last line).
#           Every line was reviewed and is understood by the authors.
#

# ---- Settings ----
REPORT_DIR="/root/bethelgen-reports"
SERVICES="apache2 mariadb"

usage() {
    cat <<EOF
Usage: sudo $(basename "$0")
       $(basename "$0") --help

Shows one readable health report for the BethelGen server: CPU load, memory
use, disk use, the apache2 and mariadb services, and the portal's answer.
The report is also saved in $REPORT_DIR.

Options:
  --help        show this message and exit

Exit status:
  0 healthy, 1 wrong usage, 2 not root, 3 missing prerequisite,
  4 the report could not be saved, 5 a problem was found

Example:
  sudo $(basename "$0")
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
if [ $# -ne 0 ]; then
    usage >&2
    exit 1
fi
if [ "$(id -u)" -ne 0 ]; then
    fail 2 "run this script as root (use sudo)."
fi
for CMD in df free curl systemctl; do
    command -v "$CMD" > /dev/null || fail 3 "the $CMD command is required."
done

mkdir -p "$REPORT_DIR" || fail 4 "cannot create $REPORT_DIR"
chmod 700 "$REPORT_DIR"
REPORT="$REPORT_DIR/bethelgen-health-$(date +%F_%H%M%S).txt"
PROBLEMS=0

# ---- Gather the numbers ----
MEM_LINE=$(free -m | grep '^Mem:' | tr -s ' ')
MEM_TOTAL=$(echo "$MEM_LINE" | cut -d' ' -f2)
MEM_USED=$(echo "$MEM_LINE" | cut -d' ' -f3)
MEM_PCT=$((MEM_USED * 100 / MEM_TOTAL))
DISK_PCT=$(df / | tail -1 | tr -s ' ' | cut -d' ' -f5)

# ---- Write the report ----
{
    echo "=============================================="
    echo " BethelGen Health Report"
    echo "=============================================="
    echo "Server : $(hostname)"
    echo "Date   : $(date '+%F %T')"
    echo "Uptime : $(uptime -p)"
    echo
    echo "---- CPU load ----"
    echo "CPU cores               : $(nproc)"
    echo "Load average (1, 5, 15m): $(cut -d' ' -f1-3 /proc/loadavg)"
    echo
    echo "---- Memory (free -h) ----"
    echo "Memory used: $MEM_PCT% ($MEM_USED MB of $MEM_TOTAL MB)"
    free -h
    echo
    echo "---- Disk use (df -h) ----"
    echo "Root filesystem used: $DISK_PCT"
    df -h /
    echo
    echo "---- Services ----"
    for SERVICE in $SERVICES; do
        if systemctl is-active --quiet "$SERVICE"; then
            echo "$SERVICE : running"
        else
            echo "$SERVICE : NOT RUNNING"
            PROBLEMS=$((PROBLEMS + 1))
        fi
    done
    HTTP_CODE=$(curl -s -o /dev/null -w '%{http_code}' http://localhost/)
    if [ "$HTTP_CODE" = "200" ]; then
        echo "portal  : answering (HTTP 200)"
    else
        echo "portal  : NOT ANSWERING (HTTP $HTTP_CODE)"
        PROBLEMS=$((PROBLEMS + 1))
    fi
    if sudo -u www-data php /var/www/bethelgen/artisan migrate:status > /dev/null 2>&1; then
        echo "app->db : connected"
    else
        echo "app->db : CANNOT REACH THE DATABASE"
        PROBLEMS=$((PROBLEMS + 1))
    fi
    echo
    echo "---- Summary ----"
    if [ "$PROBLEMS" -eq 0 ]; then
        echo "OVERALL: HEALTHY"
    else
        echo "OVERALL: $PROBLEMS PROBLEM(S) FOUND"
    fi
} > "$REPORT" || fail 4 "cannot write $REPORT"
chmod 600 "$REPORT"

cat "$REPORT"
echo
echo "Report saved: $REPORT"

if [ "$PROBLEMS" -eq 0 ]; then
    exit 0
else
    exit 5
fi
