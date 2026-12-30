#!/usr/bin/env bash
# Self-check for clean.sh. Works only in a temporary folder.
set -u
cd "$(dirname "$0")" && source ./clean.sh
T=$(mktemp -d "${TMPDIR:-/tmp}/cleaner-test.XXXXXX") && T=$(realpath "$T") || exit 1
trap 'rm -rf -- "$T"' EXIT
HOME=$T/home fails=0
ok() { if "${@:2}"; then echo "ok    $1"; else echo "FAIL  $1"; fails=$((fails + 1)); fi; }
no() { ! "$@" 2>/dev/null; }
listed() { local i; for i in ${ITEMS[@]+"${ITEMS[@]}"}; do [[ $i != "$D/$1" ]] || return 0; done; return 1; }

D=$HOME/Downloads
mkdir -p "$D/old dir/sub" "$D/mixed" "$HOME/.config/app"
touch "$D/old.zip" "$D/old dir/sub/a" "$D/mixed/old" "$D/.hidden" "$D/app.desktop" "$D/"$'odd\n\e[31mname\t' "$D/-rf"
ln -s "$HOME/.config" "$D/link"
# Change times cannot be faked, so the limit is 0 minutes here and "recent" files are dated ahead.
touch -d '+1 day' "$D/new.zip" "$D/mixed/new"
touch "$D/opened.pdf" && touch -a -d '+1 day' "$D/opened.pdf"

ok "months"            eval 'set_age "2 months" && [[ $AGE == "2 months" && $MINUTES == 86400 ]]'
ok "weeks, singular"   eval 'set_age 1W && [[ $AGE == "1 week" && $MINUTES == 10080 ]]'
ok "leading zero"      eval 'set_age 08d && [[ $MINUTES == 11520 ]]'
for bad in "" 0d 5 -3d 5y "1d;ls"; do ok "rejects age '$bad'" no set_age "$bad"; done
ok "accepts Downloads" eval '[[ $(check_dir "$D") == "$D" ]]'
for bad in "$HOME" "$T" / /etc "$HOME/.config" "$D/link" "$HOME/nope"; do ok "rejects folder ${bad#"$T"}" no check_dir "$bad"; done

add_dir Downloads "$D" 1
set_age 1d; scan
ok "everything just created is kept" test "${#ITEMS[@]}" = 0
MINUTES=0; scan
for f in old.zip "old dir" -rf link $'odd\n\e[31mname\t'; do ok "stale: $(safe "$f")" listed "$f"; done
for f in new.zip mixed opened.pdf .hidden app.desktop; do ok "kept: $f" no listed "$f"; done

for f in "${ITEMS[@]}"; do remove_item "$f" delete; done
ok "deleted only the stale ones" eval '[[ ! -e $D/old.zip && ! -e "$D/old dir" && ! -L $D/link && -e $D/new.zip && -e $D/mixed/old && -e $D/.hidden ]]'
ok "link target untouched" test -d "$HOME/.config/app"
echo; ((fails == 0)) && echo "All passed." || { echo "$fails failed."; exit 1; }
