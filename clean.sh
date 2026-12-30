#!/usr/bin/env bash
# Stale File Cleaner: finds old files in your personal folders and clears them.
# Run: curl -fsSL https://raw.githubusercontent.com/DabideBoi/stale-file-cleaner/main/clean.sh | bash
# Everything is in functions, so a half-finished download runs nothing.
set -u

B=$'\e[1m' DIM=$'\e[2m' RED=$'\e[31m' GRN=$'\e[32m' YEL=$'\e[33m' CYN=$'\e[36m' R=$'\e[0m'
LINE="      ______________________________________________________________"
NAMES=() DIRS=() PICKED=()
ITEMS=() SIZES=() TOTAL=0
AGE="30 days" MINUTES=$((30 * 1440))

# Prints the real path of a folder we may clean, or says why not.
check_dir() {
  local p home
  p=$(realpath -e -- "$1" 2>/dev/null) && [[ -d $p ]] || { echo "That folder does not exist." >&2; return 1; }
  home=$(realpath -e -- "$HOME") || return 1
  [[ "$home/" != "${p%/}/"* ]] || { echo "That is or contains your whole home folder. Pick a folder inside it." >&2; return 1; }
  [[ $p != */.* ]] || { echo "Hidden folders hold app settings, so they are not allowed." >&2; return 1; }
  [[ -O $p ]] || { echo "That folder does not belong to you." >&2; return 1; }
  printf '%s\n' "$p"
}

add_dir() { # name path picked(1/0)
  local p d
  p=$(check_dir "$2") || return 1
  for d in ${DIRS[@]+"${DIRS[@]}"}; do [[ $d != "$p" ]] || return 0; done
  NAMES+=("$1") DIRS+=("$p") PICKED+=("$3")
}

# "10d", "2 weeks", "3m" -> sets AGE and MINUTES
set_age() {
  local n unit days
  [[ ${1,,} =~ ^\ *([0-9]{1,4})\ *(d|days?|w|weeks?|m|months?)\ *$ ]] || return 1
  n=$((10#${BASH_REMATCH[1]})) unit=${BASH_REMATCH[2]:0:1}
  ((n > 0)) || return 1
  case $unit in
    d) days=$n unit=day ;;
    w) days=$((n * 7)) unit=week ;;
    m) days=$((n * 30)) unit=month ;;
  esac
  ((n == 1)) || unit+=s
  AGE="$n $unit" MINUTES=$((days * 1440))
}

# Stale = nothing in it was changed, added or opened within the limit. The -cmin test
# protects new downloads that carry an old date. If part of it is unreadable, keep it.
is_stale() {
  local recent
  recent=$(find "$1" \( -mmin "-$MINUTES" -o -cmin "-$MINUTES" -o -type f -amin "-$MINUTES" \) -print -quit 2>/dev/null) &&
    [[ -z $recent ]]
}

list_stale() { # prints "KB<tab>path<nul>"
  local i item kb
  for i in "${!DIRS[@]}"; do
    [[ ${PICKED[i]} == 1 ]] || continue
    for item in "${DIRS[i]}"/*; do # the glob leaves hidden files alone
      [[ -e $item || -L $item ]] || continue
      [[ $item != *.desktop ]] || continue # app shortcuts are old but in use
      ! mountpoint -q -- "$item" || continue
      is_stale "$item" || continue
      read -r kb _ < <(du -sk -- "$item" 2>/dev/null)
      printf '%s\t%s\0' "${kb:-0}" "$item"
    done
  done
}

scan() {
  local rec
  ITEMS=() SIZES=() TOTAL=0
  while IFS= read -r -d '' rec; do
    SIZES+=("${rec%%$'\t'*}") ITEMS+=("${rec#*$'\t'}")
    TOTAL=$((TOTAL + ${rec%%$'\t'*}))
  done < <(list_stale | sort -zn)
}

remove_item() { # path trash|delete
  if [[ $2 == delete ]]; then rm -rf --one-file-system -- "$1"
  elif command -v gio >/dev/null; then gio trash -- "$1"
  else trash-put -- "$1"; fi </dev/null 2>&1
}

has_trash() { command -v gio >/dev/null || command -v trash-put >/dev/null; }
human() { numfmt --to=iec --from-unit=1024 "$1"; }
safe() { printf '%s' "${1//[^[:print:]]/?}"; } # no terminal codes from file names
short() { safe "${1/#"$HOME"/\~}"; }

key() {
  IFS= read -rsn1 KEY <&3 || exit 0
  if [[ $KEY == $'\e' ]]; then read -rsn5 -t 0.05 _ <&3; KEY=""; fi # ignore arrow keys
  KEY=${KEY,,}
}
pause() { printf '\n      Press any key to go back... '; key; }
header() { printf '\e[H\e[2J\n%s\n\n            %s\n%s\n\n' "$LINE" "$B${CYN}STALE FILE CLEANER$R  $DIM$1$R" "$LINE"; }

menu() {
  local i mark
  header "Nothing is removed until you confirm"
  printf '         Folders to clean (press a number to switch on or off):\n\n'
  for i in "${!DIRS[@]}"; do
    mark="[ ]"; [[ ${PICKED[i]} == 1 ]] && mark="${GRN}[x]$R"
    printf '         [%d] %s %-12s %s\n' $((i + 1)) "$mark" "$(safe "${NAMES[i]}")" "$DIM$(short "${DIRS[i]}")$R"
  done
  printf '\n         [A] Add another folder\n%s\n\n' "$LINE"
  printf '         [T] Stale after: %s\n' "$B$YEL$AGE$R"
  printf '         [S] %s\n' "${B}Scan$R and show what is stale"
  printf '\n         [0] Exit\n%s\n\n' "$LINE"
  printf '      Choose an option: '
}

ask_age() {
  local a
  header "How old is stale?"
  printf '         Files not opened, changed or added in this time are stale.\n\n'
  printf '         [1] 1 week      [2] 2 weeks     [3] 1 month\n'
  printf '         [4] 3 months    [5] 6 months    [6] Type my own\n\n'
  printf '         [0] Back\n%s\n\n      Choose an option: ' "$LINE"
  key
  case $KEY in
    1) set_age 1w ;; 2) set_age 2w ;; 3) set_age 1m ;; 4) set_age 3m ;; 5) set_age 6m ;;
    6)
      printf '\n\n      Number then d, w or m (10d = 10 days, 3w = 3 weeks, 2m = 2 months): '
      IFS= read -r a <&3 || exit 0
      set_age "$a" || { printf '\n      %s\n' "${RED}Not understood, so it stays at $AGE.$R"; pause; }
      ;;
  esac
}

ask_folder() {
  local p why
  header "Add a folder"
  if ((${#DIRS[@]} >= 9)); then printf '      The list is full (9 folders).\n'; pause; return; fi
  IFS= read -e -r -p "      Folder path (Tab completes, empty = back): " p <&3 || exit 0
  [[ -n $p ]] || return
  p=${p/#\~/$HOME}
  why=$(check_dir "$p" 2>&1 >/dev/null) || { printf '\n      %s\n' "$RED$why$R"; pause; return; }
  add_dir "$(basename -- "$p")" "$p" 1
}

clean() { # trash|delete
  local i err ok=0 kb=0 failed=0 kept=0
  printf '\n\n'
  for i in "${!ITEMS[@]}"; do
    [[ -e ${ITEMS[i]} || -L ${ITEMS[i]} ]] || continue
    is_stale "${ITEMS[i]}" || { kept=$((kept + 1)); continue; } # used since the scan
    if err=$(remove_item "${ITEMS[i]}" "$1"); then
      ok=$((ok + 1)) kb=$((kb + SIZES[i]))
    else
      failed=$((failed + 1))
      printf '      %s %s\n        %s\n' "${RED}Failed:$R" "$(short "${ITEMS[i]}")" "$DIM$(safe "$err")$R"
    fi
  done
  if [[ $1 == trash ]]; then
    printf '      %s\n' "$GRN$ok moved to Trash ($(human $kb)).$R Empty the Trash to free the space."
  else
    printf '      %s\n' "$GRN$ok deleted, $(human $kb) freed.$R"
  fi
  ((kept == 0)) || printf '      %d kept because they were used since the scan.\n' "$kept"
  ((failed == 0)) || printf '      %s\n' "$RED$failed could not be removed.$R"
  pause
}

review() {
  local i word
  if [[ " ${PICKED[*]-} " != *" 1 "* ]]; then
    printf '\n\n      %s\n' "${YEL}Switch on at least one folder first.$R"; pause; return
  fi
  header "Scanning..."
  scan
  header "Not used in the last $AGE"
  if ((${#ITEMS[@]} == 0)); then printf '      %s\n' "${GRN}Nothing stale. All clean.$R"; pause; return; fi
  for i in "${!ITEMS[@]}"; do # biggest last, next to the prompt
    printf '      %7s  %s%s\n' "$(human "${SIZES[i]}")" "$(short "${ITEMS[i]}")" "$([[ -d ${ITEMS[i]} && ! -L ${ITEMS[i]} ]] && echo /)"
  done
  printf '%s\n\n      %s\n\n' "$LINE" "${B}Stale items: ${#ITEMS[@]}, $(human $TOTAL)$R"
  if has_trash; then printf '         [T] Move all to Trash\n'
  else printf '         %s\n' "${DIM}Trash needs \"gio\" or \"trash-cli\", which are not installed$R"; fi
  printf '         [D] %s\n         [0] Back, remove nothing\n\n      Choose an option: ' "${RED}Delete all forever$R"
  while :; do
    key
    case $KEY in
      t) has_trash || continue; clean trash; return ;;
      d)
        printf '\n\n      This cannot be undone. Type DELETE to continue: '
        IFS= read -r word <&3 || exit 0
        [[ $word == DELETE ]] && clean delete
        return ;;
      0) return ;;
    esac
  done
}

main() {
  local entry name type picked dir
  ((EUID != 0)) || { echo "Run this as yourself, not as root or with sudo." >&2; exit 1; }
  [[ -n ${HOME:-} && -d $HOME ]] || { echo "Your home folder was not found." >&2; exit 1; }
  # With "curl | bash" stdin is the script itself, so keys come from the terminal.
  { exec 3</dev/tty; } 2>/dev/null || { echo "Run this in a terminal." >&2; exit 1; }

  for entry in Downloads:DOWNLOAD:1 Desktop:DESKTOP:1 Documents:DOCUMENTS:0 Pictures:PICTURES:0 Videos:VIDEOS:0 Music:MUSIC:0; do
    IFS=: read -r name type picked <<<"$entry"
    dir=$(xdg-user-dir "$type" 2>/dev/null)
    # Without desktop settings xdg-user-dir answers with the home folder, which is refused.
    add_dir "$name" "$dir" "$picked" 2>/dev/null || add_dir "$name" "$HOME/$name" "$picked" 2>/dev/null
  done

  while :; do
    menu
    key
    case $KEY in
      [1-9]) if ((KEY <= ${#DIRS[@]})); then PICKED[KEY - 1]=$((1 - PICKED[KEY - 1])); fi ;;
      a) ask_folder ;;
      t) ask_age ;;
      s) review ;;
      0 | q) printf '\n\n'; exit 0 ;;
    esac
  done
}

if [[ ${BASH_SOURCE[0]:-$0} == "$0" ]]; then main; exit; fi
