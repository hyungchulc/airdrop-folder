#!/bin/bash
#
# Tests for airdrop-folder. Each one runs the script against a made-up home folder in a temporary
# directory: your own Downloads folder is never touched and the sharing service is never restarted.
#
#   bash tests/run.sh

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
TOOL="$HERE/../airdrop-folder"
# These suites exercise the real restart functions and command failure propagation. They
# never signal a live service and do not use AIRDROP_FOLDER_SKIP_RESTART to hide failures.
/bin/bash "$HERE/restart.sh" || exit 1
/bin/bash "$HERE/move.sh" || exit 1
/bin/bash "$HERE/recovery.sh" || exit 1
if [ "$(uname -s)" != Darwin ]; then
  printf 'SKIP: legacy macOS filesystem/ACL suite requires macOS; portable regressions passed.\n'
  exit 0
fi

ROOT=$(mktemp -d "${TMPDIR:-/tmp}/airdrop-folder-tests.XXXXXX")
ROOT=$(cd "$ROOT" && /bin/pwd -P)
PASSED=0
FAILED=0
OUTPUT=""
STATUS=0
ARCHIVE=""
HOME_DIR=""

cleanup() {
  chmod -R -N "$ROOT" 2>/dev/null # an access list that forbids deletion would keep the folder
  rm -rf "$ROOT"
}
trap cleanup EXIT

# A fresh home folder with an ordinary Downloads folder holding two files.
new_home() {
  HOME_DIR="$ROOT/home-$1/user"
  mkdir -p "$HOME_DIR/Downloads"
  printf 'one' >"$HOME_DIR/Downloads/one.txt"
  printf 'two' >"$HOME_DIR/Downloads/two.txt"
}

# Run the tool in the made-up home; what it printed is in OUTPUT, how it ended in STATUS.
tool() {
  OUTPUT=$(HOME="$HOME_DIR" AIRDROP_FOLDER_SKIP_RESTART=1 AIRDROP_FOLDER_ACTIONS_ARCHIVE="${ARCHIVE:-/dev/null}" \
    /bin/bash "$TOOL" "$@" 2>&1 </dev/null)
  STATUS=$?
}

# The same, started from inside a folder and with the tool named as given.
tool_in() { # tool_in FOLDER TOOL-PATH ARGUMENT…
  local folder="$1" path="$2"
  shift 2
  OUTPUT=$(cd "$folder" && HOME="$HOME_DIR" AIRDROP_FOLDER_SKIP_RESTART=1 AIRDROP_FOLDER_ACTIONS_ARCHIVE=/dev/null \
    /bin/bash "$path" "$@" 2>&1 </dev/null)
  STATUS=$?
}

# Run the tool without a command, as a person who is asked, with the answers typed one per line.
ask() { # ask ANSWER… [-- ARGUMENT…]
  local answers=""
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
    answers="$answers$1
"
    shift
  done
  if [ "$#" -gt 0 ]; then
    shift
  fi
  OUTPUT=$(printf '%s' "$answers" | HOME="$HOME_DIR" AIRDROP_FOLDER_SKIP_RESTART=1 AIRDROP_FOLDER_ASK=1 \
    AIRDROP_FOLDER_ACTIONS_ARCHIVE=/dev/null /bin/bash "$TOOL" "$@" 2>&1)
  STATUS=$?
}

# Run some of the tool's own functions in the made-up home.
# shellcheck disable=SC1090  # the tool is read in from a path that is only known here
functions() { # functions 'TARGET=…; place_link'
  (
    HOME="$HOME_DIR"
    export HOME
    export AIRDROP_FOLDER_FUNCTIONS_ONLY=1 AIRDROP_FOLDER_SKIP_RESTART=1 AIRDROP_FOLDER_ACTIONS_ARCHIVE=/dev/null
    . "$TOOL"
    eval "$1"
  ) >/dev/null 2>&1
}

check() { # check "what should hold" command…
  local what="$1"
  shift
  if "$@"; then
    PASSED=$((PASSED + 1))
  else
    FAILED=$((FAILED + 1))
    printf 'FAILED: %s\n' "$what"
    printf '  output was:\n%s\n' "$OUTPUT" | sed 's/^/    /'
  fi
}

says() { printf '%s' "$OUTPUT" | grep -q -F -- "$1"; }
# Does it say one thing and, on a later line, another?
says_in_order() { # says_in_order FIRST SECOND
  printf '%s\n' "$OUTPUT" | FIRST="$1" SECOND="$2" awk '
    !first && index($0, ENVIRON["FIRST"]) { first = NR; next }
    first && index($0, ENVIRON["SECOND"]) { found = 1 }
    END { exit found ? 0 : 1 }'
}
is_link_to() { [ -L "$1" ] && [ "$(readlink "$1")" = "$2" ]; }
is_folder() { [ -d "$1" ] && [ ! -L "$1" ]; }
is_file() { [ -f "$1" ]; }
holds() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
missing() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
ended() { [ "$STATUS" -eq "$1" ]; }
has_stock_acl() { /bin/ls -lde "$1" | grep -q "group:everyone deny delete"; }
fails() { ! "$@"; }

# The bytes a Folder Actions archive holds for a folder at the given path (see bookmark_entry in the tool).
archive_for() { # archive_for FILE PART…
  local file="$1" part="" length=0 padding=0
  shift
  : >"$file"
  for part in "$@"; do
    length=$(printf '%s' "$part" | wc -c | tr -d ' ')
    padding=$(((4 - length % 4) % 4))
    {
      printf '%b' "$(printf '\\x%02x' "$length")"
      printf '\0\0\0\001\001\0\0'
      printf '%s' "$part"
      while [ "$padding" -gt 0 ]; do
        printf '\0'
        padding=$((padding - 1))
      done
    } >>"$file"
  done
}

# ---- set, status, restore ---------------------------------------------------------------------

new_home set
mkdir -p "$ROOT/target-set"
tool set "$ROOT/target-set" --yes
check "set ends well" ended 0
check "set makes Downloads a link to the folder" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-set"
check "set keeps the original folder" is_folder "$HOME_DIR/Downloads (original)"
check "set keeps the original files where they were" holds "$HOME_DIR/Downloads (original)/one.txt" one
check "a file saved into Downloads arrives in the folder" sh -c "printf new > '$HOME_DIR/Downloads/new.txt' && [ -f '$ROOT/target-set/new.txt' ]"
check "set says how to undo" says "restore"

tool set "$ROOT/target-set" --yes
check "set again changes nothing" says "already leads to"
check "set again ends well" ended 0
check "set again leaves one original folder" missing "$HOME_DIR/Downloads (original) 2"

tool status
check "status names the folder" says "$ROOT/target-set"
check "status names the kept original" says "Downloads (original)"

tool restore --dry-run
check "a dry run of restore leaves the link" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-set"

tool restore --yes
check "restore ends well" ended 0
check "restore brings the folder back" is_folder "$HOME_DIR/Downloads"
check "restore brings the files back" holds "$HOME_DIR/Downloads/two.txt" two
check "restore leaves the files that arrived meanwhile" holds "$ROOT/target-set/new.txt" new
check "restore leaves no original folder behind" missing "$HOME_DIR/Downloads (original)"
check "restore removes its notes" missing "$HOME_DIR/Library/Application Support/airdrop-folder"

tool restore --yes
check "restore with nothing to restore says so" says "Nothing to restore"

new_home dry
tool set "$ROOT/target-dry" --dry-run
check "a dry run ends well" ended 0
check "a dry run leaves Downloads a folder" is_folder "$HOME_DIR/Downloads"
check "a dry run creates nothing" missing "$ROOT/target-dry"
check "a dry run says what it would do" says "create the folder"
check "a dry run writes no notes" missing "$HOME_DIR/Library"
check "the plan says the files stay in the original" says "what is in it stays in it"
tool set "$ROOT/target-dry" --dry-run --move
check "the plan with a move lists it after the restart, as it is done" says_in_order "restart the sharing service" "move what is in"
check "and does not say the files stay in the original" fails says "what is in it stays in it"
check "a dry run with a move leaves the files" holds "$HOME_DIR/Downloads/one.txt" one

new_home no
tool set "$ROOT/target-no"
check "without a yes nothing changes" is_folder "$HOME_DIR/Downloads"
check "without a yes it ends as not done" ended 1
check "without a yes nothing is created" missing "$ROOT/target-no"

new_home create
tool set "$ROOT/made/for me/Inbox" --yes
check "set creates a folder that is not there, spaces and all" is_folder "$ROOT/made/for me/Inbox"
check "and links to it" is_link_to "$HOME_DIR/Downloads" "$ROOT/made/for me/Inbox"

# ---- folders that cannot be used ----------------------------------------------------------------

new_home inside
tool set "$HOME_DIR/Downloads/sub" --yes
check "a folder inside Downloads is refused" ended 1
check "and Downloads stays a folder" is_folder "$HOME_DIR/Downloads"
tool set "$HOME_DIR/Downloads" --yes
check "Downloads itself is nothing to change" says "Nothing to change"
tool set "$HOME_DIR/downloads/AirDrop" --yes
check "a folder inside Downloads under another spelling is refused" ended 1
check "and Downloads stays a folder" is_folder "$HOME_DIR/Downloads"
check "and nothing was created in it" missing "$HOME_DIR/Downloads/AirDrop"
tool set "$HOME_DIR/nope/../Downloads/sub" --yes
check "a folder inside Downloads reached with .. is refused" ended 1
check "and Downloads stays a folder" is_folder "$HOME_DIR/Downloads"
check "and nothing was created on the way" missing "$HOME_DIR/nope"
tool set "$HOME_DIR" --yes
check "the home folder itself is refused" ended 1
tool set "$ROOT/home-inside" --yes
check "a folder that holds the home folder is refused" ended 1
check "and Downloads stays a folder" is_folder "$HOME_DIR/Downloads"
tool set "$ROOT/line
break" --yes
check "a name with a line break is refused" ended 1
check "and Downloads stays a folder" is_folder "$HOME_DIR/Downloads"

new_home file
printf 'x' >"$ROOT/a-file"
tool set "$ROOT/a-file" --yes
check "a file is not a folder" says "is not a folder"
check "and Downloads stays a folder" is_folder "$HOME_DIR/Downloads"

new_home nodownloads
rm -rf "$HOME_DIR/Downloads"
tool set "$HOME_DIR/Downloads/Inbox" --yes
check "with no Downloads, a folder where it would be is refused" ended 1
check "and nothing is created" missing "$HOME_DIR/Downloads"
mkdir -p "$ROOT/target-nodownloads"
tool set "$ROOT/target-nodownloads" --yes
check "with no Downloads, the link is simply made" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-nodownloads"

new_home namesake
tool set "$HOME_DIR/Downloads (original)" --yes
check "the folder may be the name the original would get" is_link_to "$HOME_DIR/Downloads" "$HOME_DIR/Downloads (original)"
check "the original then gets a number" holds "$HOME_DIR/Downloads (original) 2/one.txt" one
check "and is not put inside the new folder" missing "$HOME_DIR/Downloads (original)/Downloads"
tool restore --yes
check "restore brings the numbered original back" holds "$HOME_DIR/Downloads/one.txt" one

# ---- moving what Downloads held -----------------------------------------------------------------

new_home move
mkdir -p "$ROOT/target-move"
printf 'theirs' >"$ROOT/target-move/one.txt"
tool set "$ROOT/target-move" --yes --move
check "move brings over what has a free name" holds "$ROOT/target-move/two.txt" two
check "move replaces nothing" holds "$ROOT/target-move/one.txt" theirs
check "what could not move stays in the original" holds "$HOME_DIR/Downloads (original)/one.txt" one
check "move says what stayed" says "stayed in"

new_home moveall
mkdir -p "$ROOT/target-moveall"
tool set "$ROOT/target-moveall" --yes --move
check "move brings over everything" holds "$ROOT/target-moveall/one.txt" one
check "an emptied original is removed" missing "$HOME_DIR/Downloads (original)"
# AirDrop looks the folder up when the sharing service starts: a file received during a long move
# must already find the new folder.
check "the sharing service is restarted before the files are moved" says_in_order "Sharing service left running" "Moved 2 item(s)"
tool restore --yes
check "restore after a full move gives an empty folder" is_folder "$HOME_DIR/Downloads"
check "and the files stay where they were moved" holds "$ROOT/target-moveall/two.txt" two

new_home self
cp "$TOOL" "$HOME_DIR/Downloads/airdrop-folder"
mkdir -p "$ROOT/target-self"
tool_in "$HOME_DIR/Downloads" ./airdrop-folder set "$ROOT/target-self" --yes --move
check "run from inside Downloads, move brings the files over" holds "$ROOT/target-self/one.txt" one
check "but leaves the running script where it is" is_file "$HOME_DIR/Downloads (original)/airdrop-folder"
check "and says so" says "This script stayed"
check "and does not say the downloads are still in the original" fails says "Your earlier downloads are in"

new_home selfplain
cp "$TOOL" "$HOME_DIR/Downloads/airdrop-folder"
mkdir -p "$ROOT/target-selfplain"
tool_in "$HOME_DIR/Downloads" ./airdrop-folder set "$ROOT/target-selfplain" --yes
check "run from inside Downloads, it says where the script went" says "This script is in there now"

new_home cwd
mkdir -p "$ROOT/target-cwd"
tool_in "$HOME_DIR/Downloads" "$TOOL" set "$ROOT/target-cwd" --yes --move
check "with the terminal in Downloads, the files move" holds "$ROOT/target-cwd/two.txt" two
check "and the emptied folder is left under the terminal" is_folder "$HOME_DIR/Downloads (original)"

new_home movelink
mkdir -p "$ROOT/target-movelink" "$ROOT/target-movelink2"
tool set "$ROOT/target-movelink" --yes
tool set "$ROOT/target-movelink2" --yes --move
check "move is refused once Downloads is a link" ended 1
check "and the link stays" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-movelink"
tool set "$ROOT/target-movelink" --yes --move
check "move can resume from a recorded original at the same destination" ended 0
check "the resumed move brings over the original files" holds "$ROOT/target-movelink/two.txt" two

# ---- a second folder, and links made by hand ----------------------------------------------------

new_home repoint
mkdir -p "$ROOT/target-first" "$ROOT/target-second"
tool set "$ROOT/target-first" --yes
tool set "$ROOT/target-second" --yes
check "a second folder takes over the link" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-second"
check "the original is still the first one" is_folder "$HOME_DIR/Downloads (original)"
tool set "$HOME_DIR/Downloads/deeper" --yes
check "a folder named through the link is taken by its real path" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-second/deeper"
tool restore --yes
check "restore after three sets brings the original back" holds "$HOME_DIR/Downloads/one.txt" one

new_home taken
mkdir -p "$HOME_DIR/Downloads (original)" "$ROOT/target-taken"
tool set "$ROOT/target-taken" --yes
check "a taken name for the original gets a number" is_folder "$HOME_DIR/Downloads (original) 2"
tool restore --yes
check "restore finds the numbered original" holds "$HOME_DIR/Downloads/one.txt" one
check "and leaves the other folder alone" is_folder "$HOME_DIR/Downloads (original)"

new_home acl
chmod +a "group:everyone deny delete" "$HOME_DIR/Downloads"
mkdir -p "$ROOT/target-acl"
tool set "$ROOT/target-acl" --yes
check "the protected standard folder can be set aside" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-acl"
tool restore --yes
check "restore puts the protection back" has_stock_acl "$HOME_DIR/Downloads"
chmod -N "$HOME_DIR/Downloads"

new_home foreign
rm -rf "$HOME_DIR/Downloads"
mkdir -p "$ROOT/target-foreign" "$HOME_DIR/Downloads (original)"
printf 'not ours' >"$HOME_DIR/Downloads (original)/keep.txt"
ln -s "$ROOT/target-foreign" "$HOME_DIR/Downloads"
tool status
check "a link somebody else made is reported" says "is a link to that folder"
tool restore --yes
check "restoring a link somebody else made gives an empty folder" is_folder "$HOME_DIR/Downloads"
check "a folder that only looks like a kept original is not taken" holds "$HOME_DIR/Downloads (original)/keep.txt" "not ours"
check "but is pointed out" says "move them back yourself"

new_home dangling
tool set "$ROOT/target-dangling" --yes
rmdir "$ROOT/target-dangling"
tool status
check "a missing folder is a problem" says "is missing"
check "and status ends as trouble" ended 1

# ---- states an interrupted run or a person's own hand leaves --------------------------------------

new_home trashed
mkdir -p "$ROOT/target-trashed"
tool set "$ROOT/target-trashed" --yes
rm "$HOME_DIR/Downloads"
tool status
check "status sees a kept original without its link" says "restore"
tool set "$ROOT/target-trashed" --yes
check "set does not pile a second original on a kept one" ended 1
check "and no second original appears" missing "$HOME_DIR/Downloads (original) 2"
tool restore --yes
check "restore brings the original back although the link is gone" holds "$HOME_DIR/Downloads/one.txt" one

new_home trashedempty
mkdir -p "$ROOT/target-trashedempty"
tool set "$ROOT/target-trashedempty" --yes
rm "$HOME_DIR/Downloads"
mkdir "$HOME_DIR/Downloads"
: >"$HOME_DIR/Downloads/.localized"
tool restore --yes
check "restore swaps an empty new Downloads for the original" holds "$HOME_DIR/Downloads/one.txt" one
check "and leaves no original behind" missing "$HOME_DIR/Downloads (original)"

new_home trashedfull
mkdir -p "$ROOT/target-trashedfull"
tool set "$ROOT/target-trashedfull" --yes
rm "$HOME_DIR/Downloads"
mkdir "$HOME_DIR/Downloads"
printf 'newer' >"$HOME_DIR/Downloads/newer.txt"
tool restore --yes
check "restore does not merge a used Downloads with the original" ended 1
check "the used one keeps its file" holds "$HOME_DIR/Downloads/newer.txt" newer
check "the original keeps its files" holds "$HOME_DIR/Downloads (original)/one.txt" one
check "and it names the kept original" says "Downloads (original)"

new_home unreadable
mkdir -p "$ROOT/target-unreadable"
tool set "$ROOT/target-unreadable" --yes
rm "$HOME_DIR/Downloads"
mkdir "$HOME_DIR/Downloads"
printf 'newer' >"$HOME_DIR/Downloads/newer.txt"
: >"$HOME_DIR/Downloads/.localized"
chmod 300 "$HOME_DIR/Downloads"
tool restore --yes
check "a Downloads that cannot be read is not taken for empty" ended 1
chmod 700 "$HOME_DIR/Downloads"
check "it keeps its files" holds "$HOME_DIR/Downloads/newer.txt" newer
check "the Finder's own file included" is_file "$HOME_DIR/Downloads/.localized"
check "and the original stays kept" holds "$HOME_DIR/Downloads (original)/one.txt" one

new_home deadend
mkdir -p "$ROOT/target-deadend"
tool set "$ROOT/target-deadend" --yes
rm "$HOME_DIR/Downloads"
mkdir "$HOME_DIR/Downloads"
printf 'newer' >"$HOME_DIR/Downloads/newer.txt"
mv "$HOME_DIR/Downloads (original)/one.txt" "$HOME_DIR/Downloads (original)/two.txt" "$HOME_DIR/Downloads/"
tool restore --yes
check "once a person has emptied the kept original, restore clears it away" missing "$HOME_DIR/Downloads (original)"
check "and ends well" ended 0
check "and Downloads keeps what was merged into it" holds "$HOME_DIR/Downloads/one.txt" one
tool set "$ROOT/target-deadend" --yes
check "and set works again afterwards" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-deadend"

new_home leftover
mkdir -p "$ROOT/target-leftover" "$ROOT/target-leftover2"
tool_in "$HOME_DIR/Downloads" "$TOOL" set "$ROOT/target-leftover" --yes --move
rm "$HOME_DIR/Downloads"
mkdir "$HOME_DIR/Downloads"
printf 'newer' >"$HOME_DIR/Downloads/newer.txt"
tool set "$ROOT/target-leftover2" --yes
check "an emptied kept original does not block a new set" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-leftover2"
check "the folder that held files is the one set aside" holds "$HOME_DIR/Downloads (original) 2/newer.txt" newer
check "and the empty shell is cleared away" missing "$HOME_DIR/Downloads (original)"

new_home cut
mkdir -p "$HOME_DIR/Library/Application Support/airdrop-folder"
printf 'version=1\noriginal=%s\nacl=1\ntarget=%s\n' "$HOME_DIR/Downloads (original)" "$ROOT/target-cut" \
  >"$HOME_DIR/Library/Application Support/airdrop-folder/state"
tool restore --yes
check "after a run cut short before the rename, restore puts the protection back" has_stock_acl "$HOME_DIR/Downloads"
check "and forgets its note" missing "$HOME_DIR/Library/Application Support/airdrop-folder"
chmod -N "$HOME_DIR/Downloads"

new_home nonotes
printf 'in the way' >"$HOME_DIR/Library"
mkdir -p "$ROOT/target-nonotes"
tool set "$ROOT/target-nonotes" --yes
check "when the note for restore cannot be written, set stops" ended 1
check "and Downloads stays a folder" is_folder "$HOME_DIR/Downloads"
check "and no original is set aside" missing "$HOME_DIR/Downloads (original)"

# ---- the two steps that a folder appearing at the wrong moment could spoil ------------------------

new_home step-link
mv "$HOME_DIR/Downloads" "$HOME_DIR/Downloads (original)"
mkdir "$HOME_DIR/Downloads" "$ROOT/target-step-link"
: >"$HOME_DIR/Downloads/.localized"
check "the link replaces an empty Downloads that appeared meanwhile" functions "TARGET='$ROOT/target-step-link'; place_link"
check "and is the link, not a link inside it" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-step-link"

new_home step-link-full
mkdir "$ROOT/target-step-link-full"
check "the link does not replace a Downloads that holds files" fails functions "TARGET='$ROOT/target-step-link-full'; place_link"
check "that folder keeps its files" holds "$HOME_DIR/Downloads/one.txt" one
check "and no link is left inside it" missing "$HOME_DIR/Downloads/target-step-link-full"

new_home step-rename
mkdir "$HOME_DIR/Taken"
check "a rename onto a taken name is refused" fails functions "rename_exact '$HOME_DIR/Downloads' '$HOME_DIR/Taken'"
check "and the folder is not put inside the taken one" missing "$HOME_DIR/Taken/Downloads"
check "and stays where it was" holds "$HOME_DIR/Downloads/one.txt" one
check "a rename onto a free name works" functions "rename_exact '$HOME_DIR/Downloads' '$HOME_DIR/Free'"
check "and moved the folder itself" holds "$HOME_DIR/Free/one.txt" one

# ---- Folder Actions -----------------------------------------------------------------------------

new_home actions
ARCHIVE="$ROOT/archive-home"
archive_for "$ARCHIVE" Users user Downloads
mkdir -p "$ROOT/target-actions"
tool set "$ROOT/target-actions" --yes
check "a Folder Action on Downloads stops the change" ended 1
check "and says why" says "Folder Action"
check "and Downloads stays a folder" is_folder "$HOME_DIR/Downloads"
tool set "$ROOT/target-actions" --yes --ignore-folder-actions
check "unless told to go on" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-actions"

new_home elsewhere
ARCHIVE="$ROOT/archive-elsewhere"
archive_for "$ARCHIVE" Users user Library "Mobile Documents" "com~apple~CloudDocs" Downloads
mkdir -p "$ROOT/target-elsewhere"
tool set "$ROOT/target-elsewhere" --yes
check "a Folder Action on another folder called Downloads does not stop it" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-elsewhere"
ARCHIVE=""

# ---- asking, and words it does not know -----------------------------------------------------------

# The answers, in the order of the questions: which folder (1, 2 or q), the folder for 2, whether
# to move what Downloads holds (asked only when it holds something), and whether to go on.

new_home ask
mkdir -p "$ROOT/target ask"
ask 2 "$ROOT/target\\ ask" n y
check "asked, a dragged path with an escaped space is understood" is_link_to "$HOME_DIR/Downloads" "$ROOT/target ask"
check "asked, it also asks about what Downloads holds" says "Move it into the new folder as well?"
check "and a no leaves the files in the original" holds "$HOME_DIR/Downloads (original)/one.txt" one
check "and says nothing of iCloud for a folder elsewhere" fails says "iCloud storage"

new_home askspace
mkdir -p "$ROOT/ends in space "
ask 2 "$ROOT/ends\\ in\\ space\\  " n y
check "asked, a dragged name that ends in a space keeps it" is_link_to "$HOME_DIR/Downloads" "$ROOT/ends in space "

new_home askmove
mkdir -p "$ROOT/target-askmove"
ask 2 "$ROOT/target-askmove" y y
check "asked, a yes to the move makes the link" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-askmove"
check "and brings the files over" holds "$ROOT/target-askmove/one.txt" one
check "and the plan names the move" says "move what is in"
check "and the emptied original is removed" missing "$HOME_DIR/Downloads (original)"

new_home asksilent
mkdir -p "$ROOT/target-asksilent"
ask 2 "$ROOT/target-asksilent"
check "asked, no answer to the questions changes nothing" is_folder "$HOME_DIR/Downloads"
check "and the files stay" holds "$HOME_DIR/Downloads/two.txt" two

new_home askempty
rm "$HOME_DIR/Downloads/one.txt" "$HOME_DIR/Downloads/two.txt"
: >"$HOME_DIR/Downloads/.localized"
mkdir -p "$ROOT/target-askempty"
ask 2 "$ROOT/target-askempty" y
check "asked with an empty Downloads, there is nothing to ask about a move" fails says "Move it into the new folder as well?"
check "and the link is made" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-askempty"

new_home askflag
mkdir -p "$ROOT/target-askflag"
ask 2 "$ROOT/target-askflag" y -- --move
check "asked with --move given, the move is not asked again" fails says "Move it into the new folder as well?"
check "and the files are moved" holds "$ROOT/target-askflag/two.txt" two

new_home askyes
mkdir -p "$ROOT/target-askyes"
ask 2 "$ROOT/target-askyes" n -- --yes
check "asked with --yes, the move is still a question" says "Move it into the new folder as well?"
check "and its no is kept" holds "$HOME_DIR/Downloads (original)/one.txt" one
check "and nothing else is asked" fails says "Go on?"
check "and the link is made" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-askyes"

new_home asklink
mkdir -p "$ROOT/target-asklink" "$ROOT/target-asklink2"
tool set "$ROOT/target-asklink" --yes
ask 2 "$ROOT/target-asklink2" y
check "asked when Downloads is a link already, a move is not offered" fails says "Move it into the new folder as well?"
check "and the link takes the new folder" is_link_to "$HOME_DIR/Downloads" "$ROOT/target-asklink2"

new_home askicloud
mkdir -p "$HOME_DIR/Library/Mobile Documents/com~apple~CloudDocs"
ask 1 y y
check "asked for iCloud Drive, the folder is made there" is_link_to "$HOME_DIR/Downloads" "$HOME_DIR/Library/Mobile Documents/com~apple~CloudDocs/Downloads"
check "and the move question says what iCloud does with the files" says "iCloud storage"
check "and the files are moved there" holds "$HOME_DIR/Library/Mobile Documents/com~apple~CloudDocs/Downloads/one.txt" one

new_home quit
ask q
check "asked, q changes nothing" is_folder "$HOME_DIR/Downloads"

new_home usage
tool frobnicate
check "an unknown command is refused" ended 1
tool --version
check "the version is printed" says "airdrop-folder 0."
tool set
check "set without a folder says what it needs" says "set needs a folder"
tool status --yes
check "status takes no options" ended 1
tool restart --dry-run
check "restart takes no options, a dry run included" ended 1
tool restore --move
check "restore does not take --move" ended 1
check "and Downloads stays a folder" is_folder "$HOME_DIR/Downloads"

printf '%s passed, %s failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
