#!/bin/sh
# What DUMP_AWK makes of the names in `btrfs receive --dump`, checked against lines that
# btrfs-progs 6.6.3 printed for files created on a real btrfs filesystem (the directory
# etc/NetworkManager/system-connections/ shortened to etc/ to keep them readable).
#
# migrate-profile and check-profile read a profile's changes from that dump, and a name it gets
# wrong is a file an update silently leaves behind: a space, a backslash, a UTF-8 byte or a
# control character all arrive escaped. Run from anywhere: ./tests/dump-names.sh
# AWK=gawk ./tests/dump-names.sh runs the same checks with another awk.
set -u
R="$(CDPATH='' cd -- "$(dirname -- "$0")/../libs" && pwd)"
[ -r "$R/flipper-btrfs.sh" ] || { echo "FAIL $R/flipper-btrfs.sh not found"; exit 1; }
W="$(mktemp -d)" || { echo "FAIL mktemp -d"; exit 1; }
trap 'rm -rf "$W"' EXIT
# The libraries source each other by their installed paths; point those at copies in $W.
for f in "$R"/*.sh; do sed "s|/usr/lib/flipper-|$W/flipper-|g" "$f" > "$W/${f##*/}"; done
# shellcheck source-path=SCRIPTDIR source=../libs/flipper-btrfs.sh
. "$W/flipper-btrfs.sh"

fail=0
ck() { # ck <what> <got> <want>
    if [ "$2" = "$3" ]; then printf 'ok   %s\n' "$1"
    else printf 'FAIL %s\ngot:  %s\nwant: %s\n' "$1" "$2" "$3"; fail=1; fi
}
# The fields dump_fields splits a dump line into, joined by '|', still escaped.
# shellcheck disable=SC2016 # an awk program, not shell
fields() { printf '%s\n' "$1" | LC_ALL=C "${AWK:-awk}" "$DUMP_AWK"'
    { n = dump_fields($0); for (i = 1; i <= n; i++) printf "%s%s", (i > 1 ? "|" : ""), F[i] }'; }
# The name dump_path recovers from an escaped one, with a ']' after it so that a trailing space
# or newline survives the command substitution.
# shellcheck disable=SC2016 # an awk program, not shell
path() { printf '%s\n' "$1" | LC_ALL=C "${AWK:-awk}" "$DUMP_AWK"'{ printf "%s]", dump_path($0) }'; }
# The same, for the name printf(1) makes of $1 (octal escapes), so bytes can be spelled out.
# shellcheck disable=SC2059 # the format is what spells the bytes
want() { printf "$1]"; }

# --- splitting a line: only an unescaped space ends a field ---
ck "plain line" "$(fields 'unlink          ./@prof_snap/etc/plain')" \
    "unlink|./@prof_snap/etc/plain"
ck "escaped space stays in the field" \
    "$(fields 'rename          ./@prof_snap/o262-9-0           dest=./@prof_snap/etc/Home\ WiFi.nmconnection')" \
    'rename|./@prof_snap/o262-9-0|dest=./@prof_snap/etc/Home\ WiFi.nmconnection'
ck "escaped backslash before a separator" \
    "$(fields 'update_extent   ./@prof_snap/etc/ends\ with\\ offset=0 len=1')" \
    'update_extent|./@prof_snap/etc/ends\ with\\|offset=0|len=1'
ck "escaped backslash then escaped space" \
    "$(fields 'update_extent   ./@prof_snap/etc/back\\\ space offset=0 len=1')" \
    'update_extent|./@prof_snap/etc/back\\\ space|offset=0|len=1'
ck "trailing escaped space" \
    "$(fields 'update_extent   ./@prof_snap/etc/\ lead\ and\ trail\  offset=0 len=2')" \
    'update_extent|./@prof_snap/etc/\ lead\ and\ trail\ |offset=0|len=2'
ck "a name that contains dest=" \
    "$(fields 'update_extent   ./@prof_snap/etc/x\ dest=y offset=0 len=2')" \
    'update_extent|./@prof_snap/etc/x\ dest=y|offset=0|len=2'
ck "link names its source relative to the subvolume" \
    "$(fields 'link            ./@prof_snap/etc/renamed\ \303\251.nmconnection dest=etc/old\ net.nmconnection')" \
    'link|./@prof_snap/etc/renamed\ \303\251.nmconnection|dest=etc/old\ net.nmconnection'

# --- undoing the escapes, byte for byte ---
ck "no escape"          "$(path './@prof_snap/etc/plain')"                "$(want './@prof_snap/etc/plain')"
ck "space"              "$(path 'Home\ WiFi.nmconnection')"               "$(want 'Home WiFi.nmconnection')"
ck "backslash"          "$(path 'back\\slash.nmconnection')"              "$(want 'back\\slash.nmconnection')"
ck "UTF-8 Latin"        "$(path 'caf\303\251\ wifi.nmconnection')"        "$(want 'caf\303\251 wifi.nmconnection')"
ck "UTF-8 Cyrillic"     "$(path '\320\224\320\276\320\274.nmconnection')" "$(want '\320\224\320\276\320\274.nmconnection')"
ck "tab"                "$(path 'tab\there')"                             "$(want 'tab\there')"
ck "newline"            "$(path 'new\nline')"                             "$(want 'new\nline')"
ck "escape and bell"    "$(path 'esc\ebell\a')"                           "$(want 'esc\033bell\007')"
ck "control and DEL"    "$(path 'ctl\001del\177')"                        "$(want 'ctl\001del\177')"
# shellcheck disable=SC1003 # a quoted name that ends in a backslash
ck "ends in backslash" "$(path 'ends\ with\\')"                          "$(want 'ends with\\')"
ck "backslash, space"   "$(path 'back\\\ space')"                         "$(want 'back\\ space')"
ck "lead and trail"     "$(path '\ lead\ and\ trail\ ')"                  "$(want ' lead and trail ')"
ck "punctuation as is"  "$(path "eq=sign;semi'quote\"dq")"                "$(want "eq=sign;semi'quote\"dq")"
ck "nested directories" "$(path 'dir\ with\ space/inner\ \303\251')"      "$(want 'dir with space/inner \303\251')"

[ "$fail" = 0 ] && echo "all dump name checks ok"
exit "$fail"
