#!/bin/bash
# Command-level recovery tests. Real main/cmd/state/file code runs in disposable homes.
# The service boundary, macOS identity and ACL queries are mocked; no user's daemon is signalled.
# Run with /bin/bash on macOS (including Bash 3.2) or Linux. This does not validate AirDrop itself.

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
TOOL="${AIRDROP_FOLDER_TEST_TOOL:-$HERE/../airdrop-folder}"
ROOT=$(mktemp -d "${TMPDIR:-/tmp}/airdrop-folder-recovery.XXXXXX") || exit 1
ROOT=$(cd "$ROOT" && /bin/pwd -P)
PASSED=0
FAILED=0
OUTPUT=""
STATUS=0
CASE_HOME=""
CASE_TARGET=""
STATE=""

cleanup() { rm -rf "$ROOT"; }
trap cleanup EXIT

cat >"$ROOT/runner.sh" <<'RUNNER'
#!/bin/bash
set -u
RECOVERY_OS=$(uname -s)
RECOVERY_TOOL="$1"
shift
export AIRDROP_FOLDER_FUNCTIONS_ONLY=1
unset AIRDROP_FOLDER_SKIP_RESTART
# shellcheck disable=SC1090
. "$RECOVERY_TOOL"

# Use real filesystem operations. Only translate stat's spelling on Linux.
stat() {
  if [ "$RECOVERY_OS" = Darwin ]; then
    command stat "$@"
  elif [ "${1:-}" = -f ]; then
    shift
    local format="$1"
    shift
    format="${format//%B/%W}"
    format="${format//%m/%Y}"
    format="${format//%Lp/%a}"
    command stat -c "$format" "$@"
  else
    command stat "$@"
  fi
}
# -h is BSD mv's destination-symlink option. This adapter is only a controlled
# test stand-in; macOS uses its actual mv and real race semantics need that platform.
mv() {
  if [ -f "$HOME/fail-state-write" ] && [ "${!#}" = "$STATE_FILE" ]; then
    return 1
  fi
  if [ -f "$HOME/fail-ready-write" ] && [ "${!#}" = "$STATE_FILE" ]; then
    # Fault only the final commit, after move-pending was written and files moved.
    local operand=""
    for operand in "$@"; do
      if [ "$operand" != "$STATE_FILE" ] && [ -f "$operand" ] && grep -q '^phase=ready$' "$operand"; then
        return 1
      fi
    done
  fi
  if [ "$RECOVERY_OS" != Darwin ] && [ "${1:-}" = -n ] && [ "${2:-}" = -h ]; then
    shift 2
    local destination="${!#}"
    [ ! -L "$destination" ] || return 0
    command mv -n "$@"
  else
    command mv "$@"
  fi
}
rmdir() {
  command rmdir "$@" || return $?
  if [ "${RECOVERY_RESTART:-}" = cleanup-interrupt ] && [ "${!#}" = "$HOME/Downloads (original)" ]; then
    # The filesystem mutation completed, but the caller has not updated its journal yet.
    kill -TERM "$$"
    return 143
  fi
}
uname() {
  if [ "${1:-}" = -s ]; then
    printf 'Darwin\n'
  else
    command uname "$@"
  fi
}
has_stock_acl() { return 1; }
protect() { return 0; }
folder_action_on_downloads() { return 1; }
# Pending state must stay visible even when a separate process-age check appears healthy.
sharing_is_current() { return 0; }
restart_sharing() {
  printf 'restart\n' >>"$HOME/restart.calls"
  case "${RECOVERY_RESTART:-success}" in
    success)
      printf 'Mock service restart verified.\n'
      return 0
      ;;
    fail)
      printf 'Injected service restart failure.\n' >&2
      return 1
      ;;
    interrupt)
      kill -TERM "$$"
      return 143
      ;;
    hold)
      : >"$HOME/restart.waiting"
      local polls=0
      while [ ! -f "$HOME/restart.release" ] && [ "$polls" -lt 100 ]; do
        sleep 0.05
        polls=$((polls + 1))
      done
      [ -f "$HOME/restart.release" ]
      return $?
      ;;
    swap-original)
      command mv "$HOME/Downloads (original)" "$HOME/saved-original"
      mkdir "$HOME/Downloads (original)"
      printf 'unrelated' >"$HOME/Downloads (original)/replacement.txt"
      return 0
      ;;
    completion-fail)
      : >"$HOME/fail-state-write"
      return 0
      ;;
    ready-state-fail)
      : >"$HOME/fail-ready-write"
      return 0
      ;;
    *) return 99 ;;
  esac
}
if [ "${RECOVERY_MOVE_GUARD:-0}" = 1 ]; then
  move_contents() {
    printf 'move\n' >>"$HOME/move.calls"
    return 1
  }
fi
main "$@"
RUNNER

new_case() {
  CASE_HOME="$ROOT/$1/home"
  CASE_TARGET="$ROOT/$1/inbox"
  STATE="$CASE_HOME/Library/Application Support/airdrop-folder/state"
  mkdir -p "$CASE_HOME/Downloads" "$CASE_TARGET"
  printf 'one' >"$CASE_HOME/Downloads/one.txt"
  printf 'two' >"$CASE_HOME/Downloads/two.txt"
}

run() { # run RESTART_MODE MOVE_GUARD ARGUMENT...
  local mode="$1" guard="$2"
  shift 2
  OUTPUT=$(env HOME="$CASE_HOME" RECOVERY_RESTART="$mode" RECOVERY_MOVE_GUARD="$guard" \
    /bin/bash "$ROOT/runner.sh" "$TOOL" "$@" 2>&1 </dev/null)
  STATUS=$?
}

check() {
  local description="$1"
  shift
  if "$@"; then
    PASSED=$((PASSED + 1))
  else
    FAILED=$((FAILED + 1))
    printf 'FAIL: %s (status %s)\n%s\n' "$description" "$STATUS" "$OUTPUT" >&2
  fi
}
success() { [ "$STATUS" -eq 0 ]; }
failure() { [ "$STATUS" -ne 0 ]; }
file() { [ -f "$1" ]; }
folder() { [ -d "$1" ] && [ ! -L "$1" ]; }
missing() { [ ! -e "$1" ] && [ ! -L "$1" ]; }
holds() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
link_to() { [ -L "$1" ] && [ "$(readlink "$1")" = "$2" ]; }
says() { printf '%s\n' "$OUTPUT" | grep -q -F -- "$1"; }
not_says() { ! says "$1"; }

new_case set-failure
printf 'existing' >"$CASE_TARGET/existing.txt"
run fail 1 set "$CASE_TARGET" --yes --move
check "set propagates restart failure" failure
check "failed restart does not invoke a requested move" missing "$CASE_HOME/move.calls"
check "failed restart keeps the original's first file" holds "$CASE_HOME/Downloads (original)/one.txt" one
check "failed restart keeps the original's second file" holds "$CASE_HOME/Downloads (original)/two.txt" two
check "failed restart preserves destination contents" holds "$CASE_TARGET/existing.txt" existing
check "failed restart leaves a recoverable link" link_to "$CASE_HOME/Downloads" "$CASE_TARGET"
check "failed restart retains its recovery journal" file "$STATE"
check "failed restart does not print Done" not_says "Done."
run success 0 status
check "status reports the pending restart despite a healthy process-age mock" failure
check "pending status does not assert AirDrop saves there" not_says "AirDrop saves there."
run fail 1 set "$CASE_TARGET" --yes
check "same-target retry propagates another restart failure" failure
check "same-target retry still retains the original" holds "$CASE_HOME/Downloads (original)/one.txt" one
check "same-target retry does not report Done" not_says "Done."
run success 0 set "$CASE_TARGET" --yes --move
check "same-target move can resume after a verified restart" success
check "resume moves the first original file" holds "$CASE_TARGET/one.txt" one
check "resume moves the second original file" holds "$CASE_TARGET/two.txt" two
check "resume removes only the emptied original" missing "$CASE_HOME/Downloads (original)"
run success 0 restore --yes
check "restore after resumed move succeeds" success
check "restore after resumed move leaves files in target" holds "$CASE_TARGET/one.txt" one
check "restore after resumed move makes an ordinary Downloads" folder "$CASE_HOME/Downloads"
check "completed restore removes the recovery journal" missing "$STATE"

new_case restore-failure
run success 0 set "$CASE_TARGET" --yes
check "restore fixture set succeeds" success
printf 'new' >"$CASE_TARGET/new.txt"
run fail 0 restore --yes
check "restore propagates restart failure" failure
check "failed restore restart leaves restored Downloads a folder" folder "$CASE_HOME/Downloads"
check "failed restore restart retains restored original data" holds "$CASE_HOME/Downloads/one.txt" one
check "failed restore restart retains newly received target data" holds "$CASE_TARGET/new.txt" new
check "failed restore restart keeps its journal" file "$STATE"
run success 0 status
check "status reports a restored folder with a pending restart as incomplete" failure
run success 0 restore --yes
check "retrying restore after the folder is restored retries the service" success
check "successful restore retry clears the journal" missing "$STATE"
check "successful restore retry keeps original data" holds "$CASE_HOME/Downloads/two.txt" two
check "restore performed three service attempts including initial set" holds "$CASE_HOME/restart.calls" "$(printf 'restart\nrestart\nrestart')"

new_case explicit-restart
run success 0 set "$CASE_TARGET" --yes
run fail 0 restore --yes
run fail 0 restart
check "explicit restart propagates a service failure" failure
check "explicit restart failure keeps pending restore journal" file "$STATE"
run success 0 restart
check "explicit restart can finish an already-restored operation" success
check "explicit restart clears a completed restore journal" missing "$STATE"
check "explicit restart preserves original data" holds "$CASE_HOME/Downloads/one.txt" one

new_case state-folder
printf 'blocked' >"$CASE_HOME/Library"
run success 0 set "$CASE_TARGET" --yes
check "unwritable journal prevents changing an ordinary Downloads" failure
check "journal failure leaves Downloads a folder" folder "$CASE_HOME/Downloads"
check "journal failure leaves original contents in Downloads" holds "$CASE_HOME/Downloads/one.txt" one
check "journal failure does not set aside an original" missing "$CASE_HOME/Downloads (original)"
check "journal failure does not invoke restart" missing "$CASE_HOME/restart.calls"

new_case state-link
rm -rf "$CASE_HOME/Downloads"
mkdir "$ROOT/state-link/prior-inbox"
ln -s "$ROOT/state-link/prior-inbox" "$CASE_HOME/Downloads"
printf 'blocked' >"$CASE_HOME/Library"
run success 0 set "$CASE_TARGET" --yes
check "unwritable journal prevents repointing an existing link" failure
check "journal failure preserves existing link target" link_to "$CASE_HOME/Downloads" "$ROOT/state-link/prior-inbox"
check "journal failure on a link does not invoke restart" missing "$CASE_HOME/restart.calls"

new_case state-missing
rm -rf "$CASE_HOME/Downloads"
printf 'blocked' >"$CASE_HOME/Library"
run success 0 set "$CASE_TARGET" --yes
check "unwritable journal prevents creating a new Downloads link" failure
check "journal failure keeps absent Downloads absent" missing "$CASE_HOME/Downloads"

new_case dry-run
run fail 1 set "$CASE_TARGET" --dry-run --move
check "dry-run succeeds without reaching the failing service" success
check "dry-run leaves Downloads in place" folder "$CASE_HOME/Downloads"
check "dry-run leaves original files in place" holds "$CASE_HOME/Downloads/one.txt" one
check "dry-run creates no journal or lock directory" missing "$CASE_HOME/Library"
check "dry-run does not invoke restart" missing "$CASE_HOME/restart.calls"
check "dry-run does not invoke move" missing "$CASE_HOME/move.calls"

new_case partial-move
printf 'destination' >"$CASE_TARGET/one.txt"
run success 0 set "$CASE_TARGET" --yes --move
check "a partial move returns nonzero" failure
check "a partial move does not print Done" not_says "Done."
check "a colliding destination is not overwritten" holds "$CASE_TARGET/one.txt" destination
check "a colliding source remains recoverable" holds "$CASE_HOME/Downloads (original)/one.txt" one
check "a noncolliding source can move" holds "$CASE_TARGET/two.txt" two
check "a partial move retains its recovery journal" file "$STATE"
rm "$CASE_TARGET/one.txt"
run success 0 set "$CASE_TARGET" --yes --move
check "a partial move can resume once a collision is resolved" success
check "resume delivers the remaining original data" holds "$CASE_TARGET/one.txt" one
check "resume does not disturb already-moved data" holds "$CASE_TARGET/two.txt" two
check "resume clears the emptied original" missing "$CASE_HOME/Downloads (original)"

new_case original-swap-resume
run success 0 set "$CASE_TARGET" --yes
run swap-original 0 set "$CASE_TARGET" --yes --move
check "same-target resume rejects an original replaced during restart" failure
check "a replacement original's contents are not moved" holds "$CASE_HOME/Downloads (original)/replacement.txt" unrelated
check "replacement contents do not appear in the destination" missing "$CASE_TARGET/replacement.txt"
check "the actual original remains recoverable" holds "$CASE_HOME/saved-original/one.txt" one
check "an original-identity failure keeps the journal" file "$STATE"
check "an original-identity failure does not print Done" not_says "Done."

new_case completion-state-failure
run completion-fail 0 set "$CASE_TARGET" --yes
check "a post-restart journal completion failure returns nonzero" failure
check "a post-restart journal failure does not print Done" not_says "Done."
check "a post-restart journal failure preserves the new link" link_to "$CASE_HOME/Downloads" "$CASE_TARGET"
check "a post-restart journal failure preserves original data" holds "$CASE_HOME/Downloads (original)/one.txt" one
check "a post-restart journal failure preserves the earlier journal" file "$STATE"
run success 0 status
check "status still reports the journal operation as incomplete" failure
rm "$CASE_HOME/fail-state-write"
run success 0 restore --yes
check "recovery succeeds after journal writes become available" success
check "recovery after a journal error restores original data" holds "$CASE_HOME/Downloads/one.txt" one
check "recovery after a journal error clears the journal" missing "$STATE"

new_case full-move-state-failure
run ready-state-fail 0 set "$CASE_TARGET" --yes --move
check "a final journal failure after a full move returns nonzero" failure
check "a full move really removed the emptied original before the fault" missing "$CASE_HOME/Downloads (original)"
check "the first file survives the final journal failure in the destination" holds "$CASE_TARGET/one.txt" one
check "the second file survives the final journal failure in the destination" holds "$CASE_TARGET/two.txt" two
check "a final journal failure after a full move keeps the pending journal" file "$STATE"
check "a final journal failure after a full move does not print Done" not_says "Done."
rm "$CASE_HOME/fail-ready-write"
run success 0 restore --yes
check "restore recovers after a full move and failed final journal write" success
check "restore after that failure creates an ordinary Downloads" folder "$CASE_HOME/Downloads"
check "restore after that failure keeps first moved file in destination" holds "$CASE_TARGET/one.txt" one
check "restore after that failure keeps second moved file in destination" holds "$CASE_TARGET/two.txt" two
check "restore after that failure clears the journal" missing "$STATE"

new_case cleanup-interrupted
run success 0 set "$CASE_TARGET" --yes
rm "$CASE_HOME/Downloads"
mkdir "$CASE_HOME/Downloads"
mv "$CASE_HOME/Downloads (original)/one.txt" "$CASE_HOME/Downloads (original)/two.txt" "$CASE_HOME/Downloads/"
printf 'newer' >"$CASE_HOME/Downloads/newer.txt"
run cleanup-interrupt 0 restore --yes
check "an interruption immediately after empty-original cleanup returns nonzero" failure
check "cleanup removed only the empty kept original before interruption" missing "$CASE_HOME/Downloads (original)"
check "interrupted cleanup retains the recovery journal" file "$STATE"
check "interrupted cleanup retains the ordinary Downloads" folder "$CASE_HOME/Downloads"
check "interrupted cleanup retains files merged by the user" holds "$CASE_HOME/Downloads/one.txt" one
check "interrupted cleanup retains newer user files" holds "$CASE_HOME/Downloads/newer.txt" newer
run success 0 restore --yes
check "restore can finish interrupted empty-original cleanup" success
check "cleanup recovery keeps the merged original data" holds "$CASE_HOME/Downloads/two.txt" two
check "cleanup recovery keeps newer user files" holds "$CASE_HOME/Downloads/newer.txt" newer
check "cleanup recovery clears the journal" missing "$STATE"
check "cleanup recovery verifies a new restart after the initial set" holds "$CASE_HOME/restart.calls" "$(printf 'restart\nrestart')"

new_case interrupted
run interrupt 1 set "$CASE_TARGET" --yes --move
check "an interrupted restart exits nonzero" failure
check "an interrupted restart does not invoke move" missing "$CASE_HOME/move.calls"
check "an interrupted restart keeps original data" holds "$CASE_HOME/Downloads (original)/one.txt" one
check "an interrupted restart retains recovery journal" file "$STATE"
run success 0 restore --yes
check "restore works after interruption without a stale cooperative lock" success
check "restore after interruption restores original data" holds "$CASE_HOME/Downloads/one.txt" one
check "restore after interruption clears recovery journal" missing "$STATE"

new_case concurrent
env HOME="$CASE_HOME" RECOVERY_RESTART=hold RECOVERY_MOVE_GUARD=0 \
  /bin/bash "$ROOT/runner.sh" "$TOOL" set "$CASE_TARGET" --yes >"$ROOT/holding-output" 2>&1 </dev/null &
holding_pid=$!
polls=0
while [ ! -f "$CASE_HOME/restart.waiting" ] && [ "$polls" -lt 100 ]; do
  sleep 0.02
  polls=$((polls + 1))
done
check "concurrency fixture reaches the restart with its operation active" file "$CASE_HOME/restart.waiting"
run success 0 restart
check "a concurrent mutating command is rejected while another holds the lock" failure
check "the rejected command does not call the service" holds "$CASE_HOME/restart.calls" restart
: >"$CASE_HOME/restart.release"
wait "$holding_pid"
STATUS=$?
OUTPUT=$(cat "$ROOT/holding-output")
check "the original operation completes after its restart resumes" success
run success 0 restore --yes
check "the operation lock is released after completion" success
check "serialized recovery preserves original data" holds "$CASE_HOME/Downloads/one.txt" one

new_case original-replaced
run success 0 set "$CASE_TARGET" --yes
mv "$CASE_HOME/Downloads (original)" "$CASE_HOME/saved-original"
mkdir "$ROOT/original-replaced/unrelated"
printf 'keep' >"$ROOT/original-replaced/unrelated/keep.txt"
ln -s "$ROOT/original-replaced/unrelated" "$CASE_HOME/Downloads (original)"
run success 0 restore --yes
check "restore refuses a replaced original directory" failure
check "refusal leaves the Downloads link intact" link_to "$CASE_HOME/Downloads" "$CASE_TARGET"
check "refusal preserves unrelated replacement contents" holds "$ROOT/original-replaced/unrelated/keep.txt" keep
check "refusal preserves the real original" holds "$CASE_HOME/saved-original/one.txt" one
check "refusal keeps recovery journal" file "$STATE"

printf 'Recovery tests: %s passed, %s failed.\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
