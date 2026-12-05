# 0.1.2-rc1 candidate notes

Base: [67fe04a176f29cd1d11ad371b3f05c991d20c977](https://github.com/hyungchulc/airdrop-folder/commit/67fe04a176f29cd1d11ad371b3f05c991d20c977).
The default branch was checked and matched this commit during local preparation. The candidate
was first delivered as a patch without remote changes and is now proposed in a pull request.
The validation results below describe that local preparation; check the PR for subsequent CI results.

This is an unreleased candidate. The script reports `airdrop-folder 0.1.2-rc1`.

## Restart contract

The old function always ended by printing success. Its callers also discarded failures. This
candidate makes the function and every command caller propagate nonzero status explicitly.

The new function:

1. Discovers every current-user matching PID, distinguishing pgrep's no-match status from errors.
2. Reads UID, command basename, process state and start time for each PID.
3. Crosses the request's one-second timestamp boundary before sending TERM, then revalidates
   each exact identity immediately before signalling it. No other UID is selected.
4. Requires all old PID/start-time identities to be absent and every new identity to have a
   strictly later start time than the request second.
5. Requires the same replacement set in two observations 0.25 seconds apart.
6. Rejects missing, stale, changing or unreadable results, with a 10-second polling budget and
   a 40-poll limit. It checks the deadline again after inspection work and before success.

SharingXPCHelper is optional: its failure produces a warning and sharingd must still pass the
full verification. There is no force-kill fallback and no sudo.

The polling deadline does not individually watchdog a hung OS utility. Sampling cannot prove
future service health, and stock shell has a small identity-check-to-signal PID reuse window.
Same-PID/same-second reuse is conservatively unprovable. A real AirDrop transfer is still required.

## Files and recovery

A failed restart leaves the already-created link and original folder in place, returns 1,
prints recovery guidance and never starts the requested file migration. Automatic rollback
after a restart failure is intentionally avoided: new files might already have arrived in
the destination, and rollback would itself need another verified restart.

The note is written before folder/link mutations. Existing version-1 notes remain readable;
new notes use version 2 and record original-directory identity, Downloads identity and phase.

| Phase | Meaning and recovery |
| --- | --- |
| set-pending | Folder/link change or restart incomplete. Retry restart or restore. |
| ready | Requested operation completed. Actual AirDrop receipt still requires a transfer. |
| move-pending | A requested move has not completed, including interruption before it starts. |
| move-incomplete | Some items were retained or a move failed. Resolve collisions, then resume. |
| restore-pending | Filesystem restore or its service verification is incomplete. Retry restore. |
| restore-cleanup | An ordinary Downloads is retained while an empty kept original is cleaned up. Retry restore; its saved identity is checked. |

The explicit restart command updates the journal only after verified service replacement.
A restore journal is removed only after its folder identity and restart have been verified.
A normal folder with pending recovery is not reported as healthy just because it is a folder.

Same-destination `set FOLDER --move` can resume a recorded original. A directory swapped
during the restart wait is rejected instead of being accepted as the new original. A full
move followed by a failed final journal update remains recoverable even though the original
directory has already been removed. Restore then creates an empty Downloads; moved files stay
in the destination.

A cooperative directory lock serializes changes. SIGINT, SIGTERM and SIGHUP retain notes and
release the lock. After SIGKILL or a machine crash, a stale lock is deliberately not stolen.
Inspect `~/Library/Application Support/airdrop-folder/lock/owner` and verify that no old
airdrop-folder invocation is running before removing only that owner file and empty lock
directory. Do not delete the state file or original folder as a lock-recovery step.

## Move safeguards

- Complete a NUL-delimited file listing successfully before moving any item.
- Preserve names containing spaces, shell characters or trailing newlines.
- Check source and destination device/inode identities and reject unexpected symlinks.
- Anchor the destination using the move subshell's current directory.
- Use no-clobber moves; verify source disappearance and destination presence. On the same
  filesystem, also verify that the moved item's inode is unchanged.
- Preserve collisions, running-script and caller-working-directory exclusions.
- Stop on copy failure and keep source and any partial destination for inspection.
- Refuse to delete an unrecognized stray link; temporary links are identified by inode.
- Preserve the actual observed recovery path when a rename is nested by a competing directory.

Cross-filesystem mv is a copy followed by deletion, not a transaction. The candidate does not
hash every copied file, undo already-moved items, delete partial copies automatically, or
promise preservation under malicious concurrent filesystem modification. State writes use
unique temporary files and rename, but there is no fsync-based power-loss guarantee.

## Reproducible automated validation

Run from the candidate directory:

```bash
/bin/bash tests/run.sh
```

The runner invokes these first:

| Suite | What runs | Verified result in the preparation environment |
| --- | --- | --- |
| tests/restart.sh | Real restart/status functions with mocked process commands | 44 assertions passed |
| tests/move.sh | Actual temporary files plus deterministic filesystem failures | 25 cases passed |
| tests/recovery.sh | Real main/commands/state with mocked service/platform boundary | 118 assertions passed |

Total: 187 passing checks. Preparation used Linux x86_64 and GNU Bash 5.2.37. The Linux
adapters explicitly map BSD stat and mv behavior needed by the tests; they do not verify the
actual macOS implementations. The legacy filesystem/ACL part of tests/run.sh is explicitly
skipped on Linux. It is still run by /bin/bash on macOS.

Syntax checks and git diff whitespace checks pass. ShellCheck was not installed in the
preparation environment; the proposed CI lint step covers every shell test. No PR CI run
was part of these local results; consult the PR checks for subsequent workflow outcomes.

To reproduce old-version failures without executing its main command on your home:

```bash
git show 67fe04a176f29cd1d11ad371b3f05c991d20c977:airdrop-folder > /tmp/airdrop-folder-0.1.1-reference
bash tests/restart.sh /tmp/airdrop-folder-0.1.1-reference
AIRDROP_FOLDER_TEST_TOOL=/tmp/airdrop-folder-0.1.1-reference bash tests/move.sh
AIRDROP_FOLDER_TEST_TOOL=/tmp/airdrop-folder-0.1.1-reference bash tests/recovery.sh
```

These commands are expected to fail against 0.1.1. The first two reported restart bugs
produce exit 0 plus success text in that reference version; the candidate rejects both.
Assertion failures in the broader suites also reflect new intended behavior and are not
a count of independent upstream defects.

## macOS release gates not completed here

1. Run the full suite with /bin/bash on the target macOS version, including ACL checks.
2. Confirm real pgrep, ps UID/lstart/state/comm, BSD date and mv -n -h behavior.
3. In a logged-in account, capture old sharingd PID/start, set an ordinary local destination,
   verify the new identities, run status and restore, then verify Downloads and its ACL.
4. Send a uniquely named real AirDrop file before and after set/restore, and verify its full
   contents at the intended destination. Check Handoff recovery too.
5. Test iCloud Drive with downloaded and cloud-only files; exercise TCC denials.
6. Test APFS and an external volume, same-name collisions and fresh arrivals during --move.
   Verify ACLs, extended attributes and resource forks where applicable.
7. Interrupt a copy, fill a disposable destination volume, and disconnect a disposable
   external volume. Confirm nonzero status and inspect both source and partial target.
8. Exercise launchd delay/no-relaunch, actual permission failures, Finder recreating
   Downloads, and interruption during restore. Use disposable files and an isolated account.

A headless CI runner may not launch sharingd. That must remain a failed/unverified restart;
it must not be converted back into success to make CI green.

## Apply and revert the patch locally

Use a clean worktree at the pinned commit and place the downloaded patch outside it:

```bash
git worktree add --detach ../airdrop-folder-0.1.2-rc1-check 67fe04a176f29cd1d11ad371b3f05c991d20c977
cd ../airdrop-folder-0.1.2-rc1-check
git apply --check /absolute/path/airdrop-folder-0.1.2-rc1.patch
git apply /absolute/path/airdrop-folder-0.1.2-rc1.patch
/bin/bash tests/run.sh
```

To undo code changes only, after reviewing any subsequent edits:

```bash
git apply --reverse --check /absolute/path/airdrop-folder-0.1.2-rc1.patch
git apply --reverse /absolute/path/airdrop-folder-0.1.2-rc1.patch
```

Reversing the code patch does not restore a real Downloads folder. If the candidate has been
used on your Mac, complete its restore command first and verify that recovery notes are gone.

## Primary references

- [Pinned upstream script](https://github.com/hyungchulc/airdrop-folder/blob/67fe04a176f29cd1d11ad371b3f05c991d20c977/airdrop-folder)
- [Pinned original tests](https://github.com/hyungchulc/airdrop-folder/blob/67fe04a176f29cd1d11ad371b3f05c991d20c977/tests/run.sh)
- [Apple file_cmds mv manual source](https://github.com/apple-oss-distributions/file_cmds/blob/main/mv/mv.1)
- [GNU Bash exit status documentation](https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html)
- [GNU Bash SECONDS documentation](https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html)
