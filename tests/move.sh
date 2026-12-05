#!/bin/bash
# Deterministic file-safety regressions. Actual temporary files are used; Linux adapts only
# BSD stat and mv -h. These tests do not prove APFS, TCC, ACL, iCloud or cross-volume behavior.
# shellcheck disable=SC2329,SC2034  # the stand-ins and SELF_ID/CWD_ID are used by the tool's functions, read in below
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
TOOL=${AIRDROP_FOLDER_TEST_TOOL:-"$HERE/../airdrop-folder"}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/airdrop-folder-move-tests.XXXXXX") || exit 1
PASSED=0
FAILED=0
trap 'rm -rf "$WORK"' EXIT
export AIRDROP_FOLDER_FUNCTIONS_ONLY=1
# shellcheck disable=SC1090
. "$TOOL"
PLATFORM=$(uname -s)

if [ "$PLATFORM" != Darwin ]; then
  id_of() { stat -c '%d:%i' "$1" 2>/dev/null; }
  has_stock_acl() { return 1; }
fi
native_mv() {
  if [ "$PLATFORM" != Darwin ] && [ "${1:-}" = -n ] && [ "${2:-}" = -h ]; then
    shift 2
    # macOS mv -n -h does not follow a destination symlink. GNU mv lacks -h.
    local destination=${!#}
    [ ! -L "$destination" ] || return 0
    command mv -n "$@"
  else
    command mv "$@"
  fi
}
mv() { native_mv "$@"; }
fixture() {
  DIR="$WORK/$1"
  FROM="$DIR/from"
  TO="$DIR/to"
  mkdir -p "$FROM" "$TO"
  SELF_ID=""
  CWD_ID=""
  OUTPUT=""
  RC=0
}
run_move() {
  OUTPUT=$(move_contents "$FROM" "$TO" 2>&1)
  RC=$?
}
missing() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
holds() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
says() { case "$OUTPUT" in *"$1"*) return 0 ;; *) return 1 ;; esac; }
check() {
  local name="$1" fn="$2"
  if ( "$fn" ) >"$WORK/result" 2>&1; then
    PASSED=$((PASSED + 1))
    printf 'PASS: %s\n' "$name"
  else
    FAILED=$((FAILED + 1))
    printf 'FAIL: %s\n' "$name"
    cat "$WORK/result"
  fi
}

full_move() {
  fixture full
  printf one >"$FROM/one"
  printf hidden >"$FROM/.hidden"
  mkdir "$FROM/sub"
  printf nested >"$FROM/sub/item"
  ln -s nowhere "$FROM/broken"
  run_move
  [ "$RC" -eq 0 ] && missing "$FROM" && holds "$TO/one" one &&
    holds "$TO/.hidden" hidden && holds "$TO/sub/item" nested &&
    [ "$(readlink "$TO/broken")" = nowhere ] && says 'Moved 4 item(s)'
}
file_collision() {
  fixture collision
  printf source >"$FROM/item"
  printf destination >"$TO/item"
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/item" source && holds "$TO/item" destination
}
directory_collision() {
  fixture dircollision
  mkdir "$FROM/item" "$TO/item"
  printf source >"$FROM/item/file"
  printf destination >"$TO/item/kept"
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/item/file" source &&
    holds "$TO/item/kept" destination && missing "$TO/item/file"
}
link_collision() {
  fixture linkcollision
  printf source >"$FROM/item"
  ln -s nowhere "$TO/item"
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/item" source && [ "$(readlink "$TO/item")" = nowhere ]
}
odd_names() {
  fixture names
  printf newline >"$FROM/line"$'\n'
  printf spaces >"$FROM/- dash * ? [ ] "
  printf collision >"$TO/line"
  run_move
  [ "$RC" -eq 0 ] && holds "$TO/line"$'\n' newline &&
    holds "$TO/- dash * ? [ ] " spaces && holds "$TO/line" collision
}
listing_failure() {
  fixture findfail
  printf source >"$FROM/item"
  find() {
    case " $* " in
      *' -print0 '*) printf '%s\0' "$FROM/item"; return 1 ;;
      *) command find "$@" ;;
    esac
  }
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/item" source && missing "$TO/item" &&
    says 'nothing was moved'
}
unreadable_manifest() {
  fixture tmpfail
  printf source >"$FROM/item"
  mktemp() { return 1; }
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/item" source && missing "$TO/item"
}
late_collision() {
  fixture latecollision
  printf source >"$FROM/item"
  mv() { printf arrival >"$TO/item"; native_mv "$@"; }
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/item" source && holds "$TO/item" arrival
}
zero_without_move() {
  fixture nomove
  printf source >"$FROM/item"
  mv() { return 0; }
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/item" source && missing "$TO/item" && says 'Moved 0 item(s)'
}
source_vanished() {
  fixture vanished
  printf source >"$FROM/item"
  mv() { command mv "$FROM/item" "$DIR/saved-elsewhere"; return 0; }
  run_move
  [ "$RC" -ne 0 ] && [ -d "$FROM" ] && holds "$DIR/saved-elsewhere" source &&
    missing "$TO/item" && says 'could not verify'
}
partial_copy_failure() {
  fixture partialcopy
  printf full-source >"$FROM/item"
  printf next >"$FROM/next"
  mv() { printf partial >"$TO/${2##*/}"; return 1; }
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/item" full-source && holds "$FROM/next" next &&
    says 'partial copy' && [ -d "$FROM" ]
}
target_changes_during_listing() {
  fixture targetchange
  printf source >"$FROM/item"
  find() {
    command find "$@"
    command mv "$TO" "$DIR/old-target"
    mkdir "$TO"
    return 0
  }
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/item" source && missing "$TO/item" && missing "$DIR/old-target/item"
}
target_symlink_during_listing() {
  fixture targetlink
  printf source >"$FROM/item"
  mkdir "$DIR/elsewhere"
  find() {
    command find "$@"
    command mv "$TO" "$DIR/old-target"
    ln -s "$DIR/elsewhere" "$TO"
    return 0
  }
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/item" source && missing "$DIR/elsewhere/item"
}
source_changes_during_listing() {
  fixture sourcechange
  printf source >"$FROM/item"
  find() {
    command find "$@"
    command mv "$FROM" "$DIR/old-source"
    mkdir "$FROM"
    printf stranger >"$FROM/item"
    return 0
  }
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/item" stranger && holds "$DIR/old-source/item" source && missing "$TO/item"
}
target_changes_during_move() {
  fixture targetmidmove
  printf source >"$FROM/item"
  mv() {
    command mv "$TO" "$DIR/old-target"
    mkdir "$TO"
    native_mv "$@"
  }
  run_move
  [ "$RC" -ne 0 ] && [ -d "$FROM" ] && holds "$DIR/old-target/item" source && missing "$TO/item"
}
new_arrival_keeps_original() {
  fixture arrival
  printf source >"$FROM/item"
  mv() { native_mv "$@" || return 1; printf arrival >"$FROM/new"; }
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/new" arrival && holds "$TO/item" source
}
self_is_kept() {
  fixture self
  printf self >"$FROM/tool"
  SELF_ID=$(id_of "$FROM/tool")
  run_move
  [ "$RC" -ne 0 ] && holds "$FROM/tool" self && missing "$TO/tool"
}
working_directory_is_kept() {
  fixture cwd
  printf source >"$FROM/item"
  CWD_ID=$(id_of "$FROM")
  run_move
  [ "$RC" -ne 0 ] && [ -d "$FROM" ] && holds "$TO/item" source
}
remove_refuses_symlink() {
  fixture removesymlink
  : >"$FROM/.localized"
  ln -s "$FROM" "$DIR/link"
  if remove_if_empty "$DIR/link"; then return 1; fi
  [ -L "$DIR/link" ] && [ -f "$FROM/.localized" ]
}
rename_collision_is_safe() {
  fixture renamecollision
  printf original >"$FROM/item"
  if rename_exact "$FROM" "$TO"; then return 1; fi
  holds "$FROM/item" original && missing "$TO/from"
}
rename_race_rolls_back() {
  fixture renamerace
  rmdir "$TO"
  printf original >"$FROM/item"
  mv() {
    if [ ! -e "$TO" ]; then mkdir "$TO"; fi
    native_mv "$@"
  }
  rename_exact "$FROM" "$TO"
  local rc=$?
  [ "$rc" -eq 1 ] && holds "$FROM/item" original && missing "$TO/from"
}
rename_race_preserves_recovery() {
  fixture renamerecovery
  rmdir "$TO"
  printf original >"$FROM/item"
  mv() {
    if [ ! -e "$TO" ]; then
      mkdir "$TO"
      native_mv "$@" || return 1
      mkdir "$FROM"
      printf incoming >"$FROM/new"
      return 0
    fi
    native_mv "$@"
  }
  rename_exact "$FROM" "$TO"
  local rc=$?
  [ "$rc" -eq 2 ] && [ "$RENAME_RECOVERY_PATH" = "$TO/from" ] &&
    holds "$TO/from/item" original && holds "$FROM/new" incoming
}
link_plain() {
  fixture link
  TARGET="$TO"
  DOWNLOADS="$DIR/Downloads"
  place_link && [ -L "$DOWNLOADS" ] && [ "$(readlink "$DOWNLOADS")" = "$TARGET" ]
}
link_race_keeps_other_link() {
  fixture linkrace
  TARGET="$TO"
  DOWNLOADS="$DIR/Downloads"
  ln() {
    if [ ! -d "$DOWNLOADS" ]; then
      mkdir "$DOWNLOADS"
      command ln -s "$TARGET" "$DOWNLOADS/${TARGET##*/}"
    fi
    command ln "$@"
  }
  if place_link; then return 1; fi
  [ -d "$DOWNLOADS" ] && [ ! -L "$DOWNLOADS" ] &&
    [ "$(readlink "$DOWNLOADS/${TARGET##*/}")" = "$TARGET" ]
}
link_race_retries_owned_link() {
  fixture linkretry
  TARGET="$TO"
  DOWNLOADS="$DIR/Downloads"
  ln() {
    if [ ! -e "$DIR/raced" ]; then mkdir "$DOWNLOADS"; : >"$DIR/raced"; fi
    command ln "$@"
  }
  place_link && [ -L "$DOWNLOADS" ] && [ "$(readlink "$DOWNLOADS")" = "$TARGET" ]
}

check 'files, hidden entries, directories and symlinks move' full_move
check 'file collision preserves both files' file_collision
check 'directory collision is never merged' directory_collision
check 'dangling destination symlink is not replaced' link_collision
check 'trailing newlines and shell metacharacters keep their names' odd_names
check 'partially failed enumeration moves nothing' listing_failure
check 'manifest creation failure moves nothing' unreadable_manifest
check 'late name collision is retained' late_collision
check 'mv success without moving is incomplete' zero_without_move
check 'missing source without destination is not reported moved' source_vanished
check 'copy failure preserves source and stops further moves' partial_copy_failure
check 'replaced target after listing stops all movement' target_changes_during_listing
check 'target replaced by symlink is not followed' target_symlink_during_listing
check 'replaced source after listing is not moved' source_changes_during_listing
check 'destination stays anchored if its path changes during move' target_changes_during_move
check 'new arrivals prevent removal of original' new_arrival_keeps_original
check 'the running script is kept' self_is_kept
check 'the caller working directory is kept' working_directory_is_kept
check 'empty-folder cleanup refuses a symlink' remove_refuses_symlink
check 'rename to occupied name changes neither folder' rename_collision_is_safe
check 'directory race is rolled back without nesting' rename_race_rolls_back
check 'blocked rollback reports exact original path' rename_race_preserves_recovery
check 'link is placed with verified identity' link_plain
check 'pre-existing matching link is never deleted' link_race_keeps_other_link
check 'owned nested link is cleaned and retried' link_race_retries_owned_link
printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
