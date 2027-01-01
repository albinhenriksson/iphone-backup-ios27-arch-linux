# iphone-backup

A full, encrypted iPhone backup over USB on Arch Linux and CachyOS, in the same format that Finder and
iTunes use. You don't need a Mac.

It's a Bash script around [pymobiledevice3](https://github.com/doronz88/pymobiledevice3). It pairs the
phone, turns on encryption, takes the backup, decrypts a sample of it to prove that it can be opened,
and then takes a read-only btrfs snapshot.

Written for an iPhone 13 Pro Max on iOS 27.3.1. Commands and prompts are in Swedish, and the table below
translates them.

## Get started

```bash
git clone https://github.com/albinhenriksson/iphone-backup-ios27-arch-linux.git ~/Git/iphone-backup
mkdir -p ~/bin
ln -sf ~/Git/iphone-backup/iphone-backup.sh ~/bin/iphone-backup
~/bin/iphone-backup
```

Plug the cable straight into the computer and not into a dock. The phone asks for its passcode when it's
paired, when encryption is turned on and at the start of every backup. If it sits at 0 %, it's waiting
for the passcode.

**If you forget the backup password, the backup can't be read.** There is no way around it.

## Commands

| Command | Does |
|---|---|
| `iphone-backup` | Everything: installs what's missing, backs up, verifies, takes a snapshot |
| `iphone-backup installera` | *Install.* Only the packages. Run it again after an iOS update to upgrade the engine |
| `iphone-backup backup` | Only the backup. Incremental if there is an earlier one |
| `iphone-backup backup --full` | A full backup from scratch. The old one is set aside, so you need room for both |
| `iphone-backup verifiera` | *Verify.* Decrypts 300 random files. `--djup` (*deep*) does all of them |
| `iphone-backup foton` | *Photos.* Copies DCIM. Never deletes anything on the computer |
| `iphone-backup packa-upp` | *Unpack.* Decrypts everything to ordinary files. The result is **not** encrypted |
| `iphone-backup aterstall` | *Restore.* Writes the backup to the phone and destroys what's on it. You confirm by typing `SKRIV ÖVER` (*overwrite*) |
| `iphone-backup status` | Size, snapshots and what's left lying around |

Everything ends up in `~/iPhone-backup`. To put it somewhere else:
`IPHONE_BACKUP_DIR=/mnt/disk/iPhone-backup iphone-backup`

```
~/iPhone-backup/
  aktuell/<UDID>/     the live backup
  snapshots/<date>/   read-only btrfs snapshots, one per verified backup
  foton/DCIM/         from iphone-backup foton
```

## What isn't included

Apple doesn't allow a complete disk image. Face ID, Apple Pay, Mail, the apps themselves and
[everything already synced to iCloud](https://support.apple.com/guide/platform-support/supd99445260/web)
are left out, and that includes photos and messages.

- **Photos:** choose "Download and Keep Originals" in iCloud Photos, wait for it to finish and run
  `iphone-backup foton`.
- **Messages:** turn off Messages in iCloud before the backup.

## Why it's built this way

- **The engine comes from PyPI through uv and not from the AUR.** On 26 December 2026 the AUR package
  pulled in 34 others, failed its own `check()` and then got `qh3` 2.x although it needs `qh3 <2`. Parts
  of it crashed.
- **The password is sent over stdin.** It never shows up in `ps`, in `/proc/*/cmdline` or in the shell
  history.
- **The engine's own `--full` is never used.** It deletes `Manifest.plist`, and with it the keys to the
  old backup, before the phone has even answered (seen in 11.85.1). The script moves the old backup
  out of the way instead.
- **The encryption setting is read back from the phone.** The command can report success without having
  turned anything on.

## Tests

```bash
~/Git/iphone-backup/tests/kor.sh
TESTROT=$HOME ~/Git/iphone-backup/tests/kor.sh   # on btrfs, which also tests the snapshots
```

The tests run the whole flow against a simulated iPhone with a small backup that really is encrypted.
They go through interrupted backups, wrong passwords, missing and damaged files, two phones plugged in
at once and encryption that silently fails to turn on. They don't touch your phone, your system or
`~/iPhone-backup`. On 2 January 2027 all 26 passed with pymobiledevice3 11.85.1, not counting the btrfs one.

## Status

- The installation has been run for real on Arch.
- The backup has been run against a real iPhone.
- Restore has only been tested against the simulator. The tests don't cover `foton`.
