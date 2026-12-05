#!/bin/bash
# Portable regression tests for the real restart/status functions. No live process is
# enumerated or signalled: ps, pgrep, kill, date and sleep are shell-function mocks.
#   bash tests/restart.sh [PATH-TO-TOOL]
# Running against 0.1.1 deliberately fails the two original regressions.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
TOOL="${1:-$HERE/../airdrop-folder}"
TEST_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/airdrop-restart-tests.XXXXXX") || exit 1
trap 'rm -rf "$TEST_ROOT"' EXIT
PASSED=0
FAILED=0
OUTPUT=""
STATUS=0

# The tool's functions with the system's process tools replaced by stand-ins, in a shell of its
# own. This is a function and not the body of a $( ) because the bash 3.2 that macOS ships cannot
# read a case statement inside a command substitution.
# shellcheck disable=SC2329  # the stand-ins are called by the tool's functions, not from here
mocked() { # mocked SCENARIO FUNCTION
  local scenario="$1" operation="$2"
  export AIRDROP_FOLDER_FUNCTIONS_ONLY=1
  unset AIRDROP_FOLDER_SKIP_RESTART
  # shellcheck disable=SC1090
  . "$TOOL"
  id() { [ "$*" = '-u' ] || return 2; printf '501\n'; }
  date() {
    if [ "$1" = '+%s' ]; then
      if [ "$scenario" = bad_clock ]; then printf 'unknown\n'; return 0; fi
      if [ "$scenario" = stopped_clock ]; then printf '1000\n'; return 0; fi
      if [ "$scenario" = young_service ]; then printf '%s\n' "$((1000 + $(cat "$TEST_ROOT/ticks")))"; return 0; fi
      if [ "$(cat "$TEST_ROOT/ticks")" -eq 0 ]; then printf '1000\n'; else printf '1001\n'; fi
    elif [ "$1" = '-j' ]; then
      if [ "$scenario" = bad_date ]; then return 1; fi
      case "$4" in
        *00:00:00*) printf '900\n' ;;
        *00:00:01*) printf '1001\n' ;;
        *00:00:02*) printf '1000\n' ;;
        *00:00:03*) printf '800\n' ;;
        *00:00:04*) printf '995\n' ;;
        *00:00:05*) printf '2000\n' ;;
        *) return 1 ;;
      esac
    else
      return 2
    fi
  }
  stat() {
    [ "$1" = '-f' ] && [ "$2" = '%B' ] || return 2
    case "$scenario" in
      bad_stat) return 1 ;;
      equal_stamp) printf '900\n' ;;
      *) printf '899\n' ;;
    esac
  }
  # shellcheck disable=SC2154  # deadline is restart_sharing's own variable, seen from its callee
  sleep() {
    local ticks=0
    ticks=$(cat "$TEST_ROOT/ticks")
    printf '%s\n' "$((ticks + 1))" >"$TEST_ROOT/ticks"
    case "$scenario" in
      slow_snapshot | slow_helper) SECONDS=$((deadline - 1)) ;;
    esac
    [ "$scenario" != sleep_error ]
  }
  pgrep() {
    [ "$1" = '-U' ] && [ "$2" = '501' ] && [ "$3" = '-x' ] || return 2
    if [ "$4" = SharingXPCHelper ]; then
      if [ "$scenario" = helper_failure ] || [ "$scenario" = slow_helper ]; then printf '303\n'; return 0; fi
      return 1
    fi
    [ "$4" = sharingd ] || return 2
    case "$scenario" in
      discovery_error) return 2 ;;
      empty_success) return 0 ;;
      malformed_pid) printf 'abc\n'; return 0 ;;
      dangerous_pid) printf '0\n'; return 0 ;;
      absent | status_absent) return 1 ;;
    esac
    if [ "$scenario" = initially_absent ]; then
      if [ "$(cat "$TEST_ROOT/ticks")" -lt 3 ]; then return 1; fi
      printf '202\n'; return 0
    fi
    if [ "$scenario" = reused_before_signal ] && [ "$(cat "$TEST_ROOT/ticks")" -ge 1 ]; then
      printf '202\n'; return 0
    fi
    if [ "$(cat "$TEST_ROOT/phase")" = before ]; then
      if [ "$scenario" = multiple ]; then printf '101\n102\n'; else printf '101\n'; fi
    else
      case "$scenario" in
        signal_and_probe_failure | post_probe_error) return 2 ;;
        no_replacement) return 1 ;;
        late_replacement)
          if [ "$(cat "$TEST_ROOT/ticks")" -lt 5 ]; then return 1; fi
          printf '202\n'
          ;;
        unchanged | reused_same_start) printf '101\n' ;;
        reused_new_start) printf '101\n' ;;
        multiple_survivor) printf '101\n202\n' ;;
        multiple) printf '202\n204\n' ;;
        crash_loop)
          if [ "$(cat "$TEST_ROOT/ticks")" -ge 2 ]; then return 1; fi
          printf '202\n'
          ;;
        *) printf '202\n' ;;
      esac
    fi
  }
  ps() {
    [ "$1" = '-p' ] || return 2
    local pid="$2" time='00:00:00' state=S process_uid=501 name=/usr/libexec/sharingd
    case "$scenario" in
      ps_error) return 2 ;;
      ps_empty) return 0 ;;
      ps_race) return 1 ;;
      foreign_uid) process_uid=502 ;;
      wrong_name) name=/usr/bin/other ;;
    esac
    if [ "$pid" = 303 ]; then
      name=/usr/libexec/SharingXPCHelper
    elif [ "$pid" = 202 ] || [ "$pid" = 204 ]; then
      time='00:00:01'
    elif [ "$scenario" = reused_new_start ] && [ "$(cat "$TEST_ROOT/phase")" = after ]; then
      time='00:00:01'
    fi
    if [ "$scenario" = stale_new_pid ] && [ "$pid" = 202 ]; then time='00:00:03'; fi
    if [ "$scenario" = young_service ] && [ "$pid" = 101 ]; then time='00:00:04'; fi
    if [ "$scenario" = young_service ] && [ "$pid" = 202 ]; then time='00:00:05'; fi
    if [ "$scenario" = same_second_new_pid ] && [ "$pid" = 202 ]; then time='00:00:02'; fi
    if [ "$scenario" = reused_before_signal ] && [ "$pid" = 101 ] && [ "$(cat "$TEST_ROOT/ticks")" -ge 1 ]; then name=/usr/bin/other; fi
    if [ "$scenario" = zombie ] && [ "$pid" = 202 ]; then state=Z; fi
    if [ "$scenario" = stopped ] && [ "$pid" = 202 ]; then state=T; fi
    if [ "$scenario" = bad_state ]; then state='?'; fi
    if { [ "$scenario" = slow_snapshot ] && [ "$pid" = 202 ] && [ "$(cat "$TEST_ROOT/ticks")" -ge 2 ]; } ||
      { [ "$scenario" = slow_helper ] && [ "$pid" = 303 ]; }; then
      # Consume the last second inside a probe, after the loop's entry check.
      /bin/sleep 1.1
    fi
    printf '%s Mon Jan 1 %s 2024 %s %s\n' "$process_uid" "$time" "$state" "$name"
  }
  kill() {
    [ "$1" = '-TERM' ] || return 2
    printf '%s\n' "$2" >>"$TEST_ROOT/signals"
    cat "$TEST_ROOT/ticks" >"$TEST_ROOT/signal-tick"
    if [ "$2" = 303 ]; then return 1; fi
    printf 'after\n' >"$TEST_ROOT/phase"
    case "$scenario" in signal_and_probe_failure | signal_failure) return 1 ;; esac
    return 0
  }
  # Only the upstream reproduction uses killall; retain a safe stub for that run.
  killall() {
    printf 'after\n' >"$TEST_ROOT/phase"
    case "$scenario" in signal_and_probe_failure | signal_failure) return 1 ;; esac
    return 0
  }
  "$operation" 2>&1
}

run_case() { # run_case SCENARIO [FUNCTION]
  local scenario="$1" operation="${2:-restart_sharing}"
  printf 'before\n' >"$TEST_ROOT/phase"
  printf '0\n' >"$TEST_ROOT/ticks"
  : >"$TEST_ROOT/signals"
  OUTPUT=$(mocked "$scenario" "$operation")
  STATUS=$?
}

check_result() { # check_result DESCRIPTION EXPECTED-STATUS
  local description="$1" expected="$2"
  if { [ "$expected" = success ] && [ "$STATUS" -eq 0 ]; } ||
    { [ "$expected" = failure ] && [ "$STATUS" -ne 0 ] && [[ "$OUTPUT" != *'Restarted the sharing service'* ]]; }; then
    PASSED=$((PASSED + 1))
    printf 'PASS: %s\n' "$description"
  else
    FAILED=$((FAILED + 1))
    printf 'FAIL: %s (exit %s)\n%s\n' "$description" "$STATUS" "$OUTPUT"
  fi
}

run_case signal_and_probe_failure
check_result 'signal failure followed by a failed probe never reports success' failure
run_case unchanged
check_result 'the old process remaining alive times out' failure
run_case success
check_result 'a fresh replacement stable across two observations succeeds' success
run_case reused_new_start
check_result 'PID reuse is accepted only with a distinct newer start time' success
run_case reused_same_start
check_result 'PID reuse with an indistinguishable start time fails closed' failure
run_case multiple
check_result 'all original identities are replaced, not just the first PID' success
run_case multiple_survivor
check_result 'a new process beside a surviving old process cannot pass' failure
run_case stale_new_pid
check_result 'a different PID with an old start time cannot pass' failure
run_case same_second_new_pid
check_result 'a replacement in the request second is conservatively rejected' failure
run_case absent
check_result 'no running service does not become restart success' failure
run_case no_replacement
check_result 'successful TERM without a replacement times out' failure
run_case crash_loop
check_result 'a replacement that disappears before the second observation fails' failure
run_case zombie
check_result 'a zombie is not a running replacement' failure
run_case stopped
check_result 'a stopped process is not a running replacement' failure
run_case bad_state
check_result 'an unrecognized process state fails closed' failure
run_case initially_absent
check_result 'an initially absent service can pass after a fresh stable launch' success
run_case late_replacement
check_result 'a delayed replacement can pass within the bounded poll budget' success
run_case reused_before_signal
check_result 'a PID reused before TERM is left alone while a fresh service is verified' success
if [ ! -s "$TEST_ROOT/signals" ]; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); fi
run_case discovery_error
check_result 'pgrep errors are distinct from no matches' failure
run_case post_probe_error
check_result 'pgrep failure after the signal is propagated' failure
run_case empty_success
check_result 'pgrep success with no PID is invalid' failure
run_case malformed_pid
check_result 'a malformed PID is rejected before signalling' failure
run_case dangerous_pid
check_result 'PID zero is never signalled' failure
if [ ! -s "$TEST_ROOT/signals" ]; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); fi
run_case foreign_uid
check_result 'a PID owned by another account is not accepted' failure
if [ ! -s "$TEST_ROOT/signals" ]; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); fi
run_case wrong_name
check_result 'a reused PID for another program is not accepted' failure
run_case ps_error
check_result 'ps errors are propagated' failure
run_case ps_empty
check_result 'empty ps output is not evidence of a restart' failure
run_case ps_race
check_result 'a permanently unstable snapshot reaches the bounded retry limit' failure
run_case bad_date
check_result 'unparseable process start times fail closed' failure
run_case bad_clock
check_result 'an invalid wall clock fails closed' failure
run_case stopped_clock
check_result 'a nonadvancing clock cannot cause an infinite boundary wait' failure
run_case sleep_error
check_result 'a failed wait does not spin or report success' failure
run_case slow_snapshot
check_result 'a snapshot that finishes after the deadline cannot report success' failure
run_case slow_helper
check_result 'a helper inspection that exhausts the deadline aborts the restart' failure
if [ ! -s "$TEST_ROOT/signals" ]; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); printf 'FAIL: no process should be signalled after helper inspection exhausts the deadline\n'; fi
# The clock stands at 1000 plus one per wait and the service started at 995: launchd's ten
# seconds are over once the clock passes 1005, that is after six waits.
run_case young_service
check_result 'a service that started moments ago is restarted once it has run long enough' success
if [ "$(cat "$TEST_ROOT/signal-tick" 2>/dev/null || printf 0)" -ge 6 ]; then PASSED=$((PASSED + 1)); else FAILED=$((FAILED + 1)); printf 'FAIL: the young service was signalled before its minimum runtime was over\n'; fi
run_case helper_failure
check_result 'an optional helper failure does not hide a verified sharingd restart' success
run_case success sharing_is_current
check_result 'a service started strictly after link creation is current' success
run_case equal_stamp sharing_is_current
check_result 'equal start and link timestamps are not treated as proof' failure
run_case bad_stat sharing_is_current
check_result 'unreadable link timestamps do not imply health' failure
run_case status_absent sharing_is_current
check_result 'status does not call an absent service current' failure
run_case discovery_error sharing_is_current
check_result 'status propagates discovery failure conservatively' failure
printf '\nRestart regressions: %s passed, %s failed.\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
