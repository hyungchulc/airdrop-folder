# 0.1.2 notes

What changed from 0.1.1 ([67fe04a](https://github.com/hyungchulc/airdrop-folder/commit/67fe04a176f29cd1d11ad371b3f05c991d20c977)),
what the tests cover, and what was and was not checked on a Mac before the release. The work
came in as [pull request 1](https://github.com/hyungchulc/airdrop-folder/pull/1), prepared on
Linux with stand-ins for the process tools and then validated on macOS.

## Restart contract

The old function always ended by printing success. Its callers also discarded failures. This
version makes the function and every command caller propagate nonzero status explicitly.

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

Before any of that, a sharingd that started less than about ten seconds ago is left to reach
that age. launchd holds back a service that exits within its first 10 seconds (the "minimum
runtime" that `launchctl print` shows for it), and longer each time. On macOS 27.3 a sharingd
stopped one second after its start stayed away for 21 seconds, past the budget above. This
shows when two changes follow each other at once, such as `set` and then `restore`.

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

Cross-filesystem mv is a copy followed by deletion, not a transaction. The script does not
hash every copied file, undo already-moved items, delete partial copies automatically, or
promise preservation under malicious concurrent filesystem modification. State writes use
unique temporary files and rename, but there is no fsync-based power-loss guarantee.

## Automated tests

```bash
/bin/bash tests/run.sh
```

| Suite | What runs | Checks |
| --- | --- | --- |
| tests/restart.sh | The restart and status functions, with stand-ins for the process tools | 46 |
| tests/move.sh | Real temporary files plus injected filesystem failures | 25 |
| tests/recovery.sh | The commands and the recovery note, with a stand-in for the service | 118 |
| the rest of tests/run.sh | Made-up home folders on a real macOS filesystem, access-control entry included (macOS only) | 164 |

On Linux the first three run, with adapters for BSD `stat` and `mv -h`; they say nothing about
the macOS tools themselves. The GitHub workflow runs everything on a macOS machine with the
system's bash 3.2, lints every script, and then sets and restores that machine's real Downloads
folder with real restarts of its sharing service.

To see the two restart faults of 0.1.1 (a success message after a failed signal and a failed
probe, and after the old process kept running), run the restart suite against that version:

```bash
git show 67fe04a176f29cd1d11ad371b3f05c991d20c977:airdrop-folder > /tmp/airdrop-folder-0.1.1-reference
bash tests/restart.sh /tmp/airdrop-folder-0.1.1-reference
```

## Checked on a Mac before the release

macOS 27.3, Apple silicon, a logged-in account, 2026-12-06:

- `/bin/bash tests/run.sh` in full: 353 checks passed.
- The tools the script relies on behave as it expects: `pgrep` ends with 1 for no match, `ps`
  with 1 and no output for a missing PID, `ps -o uid=,lstart=,state=,comm=` and BSD `date -j -f`
  give a start time, `stat -f %B` gives a link's own creation time, `mv -n -h` neither follows
  nor replaces a link to a folder, and `mv -n` ends with 0 when it skipped a taken name.
- `restart` on the real account: sharingd was replaced (new PID, later start time), and its own
  log line about the Downloads directory appears at each start.
- In a made-up home folder with real restarts: `set --move` with one name taken (the item stays,
  exit 1, note `move-incomplete`), the resumed move after the collision was cleared, `status`,
  `restore` (files back, access-control entry back, note gone), and a second set and restore.
- On the real account, whose Downloads was already a link to iCloud Drive > Downloads:
  `restore`, `set icloud`, and `set icloud --move` to clear the empty kept folder. Afterwards
  the link, the folder it leads to and that folder's entry count were as before.

## Not checked

- No AirDrop file was sent before or after these runs, so delivery with 0.1.2 and Handoff
  recovery are not observed. The one observed transfer is the 0.1.0 one in the README.
- iCloud files that are only in the cloud, and a refusal by macOS privacy protection (TCC).
- A folder on an external volume: copies across disks, a full or disconnected disk, an
  interrupted copy, extended attributes and resource forks, files arriving during `--move`.
- sharingd never coming back, Finder recreating Downloads at the wrong moment, and an
  interruption during `restore`, other than through the stand-ins in the tests.

## Primary references

- [Pinned upstream script](https://github.com/hyungchulc/airdrop-folder/blob/67fe04a176f29cd1d11ad371b3f05c991d20c977/airdrop-folder)
- [Pinned original tests](https://github.com/hyungchulc/airdrop-folder/blob/67fe04a176f29cd1d11ad371b3f05c991d20c977/tests/run.sh)
- [Apple file_cmds mv manual source](https://github.com/apple-oss-distributions/file_cmds/blob/main/mv/mv.1)
- [GNU Bash exit status documentation](https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html)
- [GNU Bash SECONDS documentation](https://www.gnu.org/software/bash/manual/html_node/Bash-Variables.html)
