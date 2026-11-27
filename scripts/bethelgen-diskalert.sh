#!/bin/bash
#
# bethelgen-diskalert.sh
# Purpose : Warn clearly when disk use on the BethelGen server passes a
#           threshold set by the user, and exit with a non-zero status.
# Authors : Apin, Kimberly N. (BSIT 4A, Group 9, BethelGen)
# Usage   : bethelgen-diskalert.sh THRESHOLD [MOUNT_POINT]
#           bethelgen-diskalert.sh --help
# AI use  : Written with the help of Claude (Anthropic), an AI assistant.
#           AI-assisted lines: the entire file (line 1 to the last line).
#           Every line was reviewed and is understood by the authors.
#

usage() {
    cat <<EOF
Usage: $(basename "$0") THRESHOLD [MOUNT_POINT]
       $(basename "$0") --help

Checks disk use and warns when it is above THRESHOLD percent.

Arguments:
  THRESHOLD     a whole number from 1 to 99 (percent)
  MOUNT_POINT   the filesystem to check (default: /)

Options:
  --help        show this message and exit

Exit status:
  0 disk use is at or below the threshold, 1 wrong usage,
  3 the mount point does not exist, 5 disk use is ABOVE the threshold

Examples:
  $(basename "$0") 80
  $(basename "$0") 90 /backup
EOF
}

fail() {
    echo "FAILURE: $2" >&2
    exit "$1"
}

# ---- Check the input ----
if [ "$1" = "--help" ]; then
    usage
    exit 0
fi
if [ $# -lt 1 ] || [ $# -gt 2 ]; then
    usage >&2
    exit 1
fi

THRESHOLD="$1"
if [ $# -eq 2 ]; then
    MOUNT="$2"
else
    MOUNT="/"
fi

echo "$THRESHOLD" | grep -qE '^[0-9]+$' || fail 1 "THRESHOLD must be a whole number, for example 80."
if [ "$THRESHOLD" -lt 1 ] || [ "$THRESHOLD" -gt 99 ]; then
    fail 1 "THRESHOLD must be from 1 to 99."
fi
[ -e "$MOUNT" ] || fail 3 "$MOUNT does not exist."

# ---- Measure ----
USE=$(df -P "$MOUNT" | tail -1 | tr -s ' ' | cut -d' ' -f5 | tr -d '%')
FS=$(df -P "$MOUNT" | tail -1 | tr -s ' ' | cut -d' ' -f6)
AVAIL=$(df -h "$MOUNT" | tail -1 | tr -s ' ' | cut -d' ' -f4)

# ---- Decide ----
if [ "$USE" -gt "$THRESHOLD" ]; then
    echo "WARNING: disk use on $FS is $USE%, above the threshold of $THRESHOLD%. Only $AVAIL free." >&2
    echo "Action : delete old backups in /backup/bethelgen or add disk space." >&2
    exit 5
else
    echo "OK: disk use on $FS is $USE%, at or below the threshold of $THRESHOLD% ($AVAIL free)."
    exit 0
fi
