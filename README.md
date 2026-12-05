# airdrop-folder

**Choose the folder AirDrop saves into on your Mac.**

**English** · [한국어](README.ko.md)

macOS has no setting for where AirDrop puts the files you receive: they go to Downloads. The usual
answer is a Folder Action or an app that moves each file a moment after it arrives.
`airdrop-folder` changes where the files arrive in the first place.

- One command sets it, one command undoes it.
- No `sudo`, no change to System Integrity Protection, nothing installed that keeps running.
- Your Downloads folder is kept, not deleted.

```console
$ ./airdrop-folder set icloud
AirDrop files, and everything else that is saved into Downloads, will arrive in:
  ~/Library/Mobile Documents/com~apple~CloudDocs/Downloads

  - rename ~/Downloads to ~/Downloads (original) (what is in it stays in it)
  - make ~/Downloads a link to ~/Library/Mobile Documents/com~apple~CloudDocs/Downloads
  - restart the sharing service, so that AirDrop notices

Go on? [y/N]
```

## Use

Open Terminal (it starts in your home folder), download the script (one file, plain shell) and run it:

```bash
curl -fsSLO https://github.com/hyungchulc/airdrop-folder/releases/latest/download/airdrop-folder
chmod +x airdrop-folder
./airdrop-folder
```

Without arguments it asks which folder you want: iCloud Drive's Downloads, or any folder you type or
drag into the window. When your Downloads folder has files in it, it also asks whether to move them
into the new folder. Or name the folder yourself:

```bash
./airdrop-folder set icloud               # iCloud Drive > Downloads
./airdrop-folder set ~/Documents/Inbox    # any folder; it is created if it is not there
./airdrop-folder status                   # where files go now, and whether AirDrop has noticed
./airdrop-folder restore                  # make ~/Downloads the ordinary folder again
```

| Option | With | What it does |
| --- | --- | --- |
| `--dry-run` | `set`, `restore` | Shows the steps and changes nothing. |
| `--yes` | `set`, `restore` | Does not ask before changing. |
| `--move` | `set` | Also moves what is in Downloads now into the new folder. Nothing there is replaced; what cannot move stays in `Downloads (original)`. When everything moved, the emptied `Downloads (original)` is removed. |
| `--ignore-folder-actions` | `set` | Goes on although a Folder Action is attached to Downloads (see below). |

macOS may ask whether your terminal may access the Downloads folder or iCloud Drive. The script needs
that to rename the folder or to create the new one.

## Before you run it: all of Downloads moves, not only AirDrop

AirDrop has no folder of its own. It saves into your Downloads folder, so the only handle is the
Downloads folder itself. After `set`, everything that saves into `~/Downloads` arrives in the folder
you chose: AirDrop files, and browser downloads and whatever else used Downloads before. If you want
AirDrop in one folder and downloads in another, this is not the tool, and I know of no supported way.

A few things follow from that:

- The Finder sidebar and the Dock may keep showing the earlier folder. Drag the new one there.
- An app that was allowed to use "the Downloads folder" may ask again, or may want you to pick the
  folder in its save dialog.
- With iCloud Drive as the folder, your downloads are uploaded and count against your iCloud storage.
- With a folder on another disk, AirDrop and downloads have nowhere to go while the disk is
  disconnected. The script tells you when the folder is on another disk. I have not tried that case.

## What it does, step by step

`set`:

1. Renames `~/Downloads` to `~/Downloads (original)`. Its files stay in it.
2. Makes `~/Downloads` a symbolic link to the folder you chose.
3. Restarts your account's `sharingd` and verifies its PID/start-time replacement. AirDrop and
   Handoff may pause. A missing, stale or unreadable process is not reported as success. When the
   service itself started less than about ten seconds ago, the script first waits those seconds:
   macOS holds back a service that is stopped that soon.
4. Only after a verified restart, with `--move`: moves what `Downloads (original)` holds into the
   new folder. A failed restart leaves those files and the recovery note in place and returns 1.

`restore` removes the link, renames `Downloads (original)` back and restarts the sharing service
again. Files that arrived in the meantime stay in the folder you had chosen. After `--move` there may
be no original left to rename back; `restore` then gives you an empty Downloads folder and your files
stay where they were moved.

It keeps one small note about what it changed in `~/Library/Application Support/airdrop-folder/`,
and removes it only after `restore` verifies the sharing service restart. The note is written before
any folder/link mutation, so `restore` also finds
your original folder after an interrupted run, or when the link was removed by hand. macOS protects
the Downloads folder from deletion with an access-control entry; the script takes that entry off to
rename the folder and puts it back on `restore`.

It uses no-clobber moves and does not merge conflicting directory names. A partial move returns 1,
keeps the remaining original and reports what happened. Resolve any collisions, then repeat
`set` with the same destination and `--move` to resume from the recorded original. A failed copy
can leave a partial destination; inspect both copies before resolving that collision.

One cooperating operation runs at a time. Catchable interruptions retain recovery notes and release
the operation lock. Recovery after a machine crash or `SIGKILL`, shell race limits and cross-volume
copy limitations are described in the [0.1.2 notes](docs/NOTES-0.1.2.md). A verified process restart is not proof that
an AirDrop transfer was received; test an actual transfer before relying on the chosen folder.

## Why this works, and why a link alone often seems not to

On macOS 27.3, AirDrop's receiving side asks the system for the user's Downloads directory, takes
that folder's real path and is then allowed to write there (the lookup is `SFAirDropDownloadsURL` in
the Sharing framework). No preference is read on the way, which is why there is no hidden
`defaults write` for it. A link is followed, though: the real path of a linked `~/Downloads` is the
folder the link leads to.

The lookup happens when the sharing service starts, and the folder it found then is the one it may
write to for as long as it runs. So a link made while the service is running is, as far as I can
tell, not picked up until the service starts again, and files received in between can end up in
`/private/tmp`. That fits [a report where files kept landing in `/private/tmp`][tidbits] until the
next fresh login. The script therefore restarts the service itself, and `status` tells you when the
service has been running since before the link was made.

The idea of linking Downloads elsewhere is not new; see for example
[this guide for keeping Downloads in iCloud Drive][rittner], which removes the original folder with
`sudo rm -rf`. What this script adds is the restart, keeping the original folder, the checks, and
the undo.

[tidbits]: https://talk.tidbits.com/t/airdrop-private-tmp-instead-of-downloads/30119
[rittner]: https://wolfgangrittner.dev/mac-os-downloads-in-icloud-drive/

## Folder Actions

If you already move AirDrop files with a Folder Action on Downloads, remove it first. After the
change that action would be attached to the new folder itself, and an action that moves files out of
"Downloads" could then move them onto themselves. `set` stops when it finds a Folder Action on your
Downloads folder and tells you how to remove it. You no longer need it: the files arrive in the right
folder.

## What has been checked

The AirDrop transfer in the table was made with 0.1.0. For 0.1.2 the same Mac ran the whole test
suite, real restarts of the sharing service, and `restore` followed by `set icloud` on its real
account; no AirDrop file was sent again. What was and was not checked for 0.1.2 is listed in the
[0.1.2 notes](docs/NOTES-0.1.2.md).

| macOS | Mac | Folder | Result |
| --- | --- | --- | --- |
| 27.3 | Apple silicon | iCloud Drive > Downloads | AirDrop files arrive in the folder |

That is one Mac so far, and no report from anyone else yet. No step uses anything that System
Integrity Protection guards, but until other Macs have confirmed it, treat your first transfer as the
test: if the file does not arrive, `restore` undoes the change.

The script's own steps are covered by tests that run on GitHub's macOS machines: checks against made-up
home folders, and one run that sets and restores the machine's real, protected Downloads
folder (macOS 26.7 when this was written). Those machines cannot receive an AirDrop, so whether
AirDrop follows the link on your macOS version is something only a real transfer shows.

If you try it, please [open an issue](https://github.com/hyungchulc/airdrop-folder/issues) with your
macOS version, the kind of folder and whether the file arrived. Both answers help, and the table
grows from them.

## If a file does not arrive

1. Run `./airdrop-folder status`. It says where files go and whether the sharing service has started
   since the change; `./airdrop-folder restart` restarts it.
2. Look in `/private/tmp`. That is where macOS has left AirDrop files it could not put in place.
3. `./airdrop-folder restore` makes `~/Downloads` the ordinary folder again.

## Tests

```bash
bash tests/run.sh
```

The runner first executes process, file-safety and command-recovery regressions on Linux or macOS.
Process commands are mocked, so no real daemon is signalled. On macOS it then runs the original
temporary-home filesystem/ACL suite, which still uses `AIRDROP_FOLDER_SKIP_RESTART=1` only for that
filesystem layer. On other systems that macOS-only layer is explicitly skipped.

Individual suites: `bash tests/restart.sh`, `bash tests/move.sh`, `bash tests/recovery.sh`.
The GitHub workflow runs the same suites on a macOS machine and then sets and restores that
machine's real Downloads folder, with real restarts of its sharing service. It cannot receive an
AirDrop.

## License

[MIT](LICENSE)
