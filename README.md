# ROM Splitter — ArkOS/dArkOS Dual Storage Manager

ROM Splitter distributes games between the primary ROM partition (`/roms`) and a second microSD card (`/roms2`) without changing the paths used by EmulationStation or emulators.

See [CHANGELOG.md](CHANGELOG.md) for release history and known limitations.

Games stored physically on SD2 are bind-mounted back to their original `/roms/<system>/<game>` locations. If SD2 is absent, the console and games remaining on SD1 continue to work normally.

> **1.0.0** adds runtime detection and busy-card checks. Close games and video previews before unmounting. Wait for confirmation before removing the card. Formatting erases the selected device.

> [!WARNING]
> **R36S-V12 | SD2 reinsertion**  
> The tested unit kept the device listed after removal, so automatic reinsertion detection failed. Prefer booting with SD2 inserted. Close games and previews, select **Safely unmount SD2** and wait for confirmation before removal. After reinsertion, use **D · Detect SD2 now**. If that fails, shut down from the menu and boot with SD2 inserted. Manual detection worked in testing, but the kernel logged MMC error -110 and an exFAT warning. If warnings appear, back up your data and check the unmounted card before further writes. Avoid formatting to fix detection.
## Features

- Detects candidate secondary storage devices and protects devices containing `/`, `/boot`, or `/roms`.
- Prepares SD2 as exFAT with the `ROMS2` label and mounts it at `/roms2`.
- Reads systems from EmulationStation and shows game size and SD1/SD2 location.
- Browses games by physical storage using the flow SD1/SD2 → system → games.
- Displays progressive scan feedback whenever a system game list is built or refreshed.
- Transfers one or multiple files/directories with free-space checks, SHA-256 verification and rollback on failure.
- Permanently deletes selected games from SD1 or SD2 after an explicit confirmation.
- Blocks moving, deleting and formatting when the battery sensor reports 22% or lower. This two-point safety margin covers the observed R36H discrepancy (19% in EmulationStation versus 21% from the kernel sensor); the intended user-facing limit remains 20%. If the level cannot be read, it warns but allows the operation. Diagnostics shows the sensor reading used.
- Restores bind mounts automatically after boot using a manifest stored on SD2.
- Supports safely switching between multiple SD2 cards using UUID-based local profiles.
- Groups CUE tracks, M3U multidisc sets and matching PortMaster launcher/directories.
- Discovers games copied directly to SD2 from a computer or over the network.
- Provides diagnostics, mount repair and safe unmount operations.
- Supports built-in handheld controls through the firmware's `gptokeyb` or `oga_controls`, with keyboard fallback.
- Leaves `gamelist.xml`, artwork and media out of normal game transfers.

## Supported controls

Automatic controller profile detection covers Anbernic RG351/RG353/RG503, R35S, R36S, R36H, RGB10, RK2020, OGA, OGS and GameForce devices.

```text
D-Pad / analog stick  Navigate
A                     Confirm
B                     Previous screen / cancel
X                     Mark or unmark a checklist item
START                 Previous screen
```

B closes only the current screen. On the main menu, exit using the explicit `Exit` option. The active input backend is displayed under `Diagnostics`.

If device detection fails, set `ROMS2_OGA_PROFILE` in the launcher to `anbernic`, `chi`, `oga`, `ogs`, or `rk2020`.

## Requirements

The following commands are expected on ArkOS/dArkOS:

- Bash
- util-linux: `lsblk`, `findmnt`, `mount`, `blkid`
- `unzip`
- `sha256sum`
- `rsync` (recommended; `cp` is the fallback)
- `dialog` or `whiptail` (recommended)
- `oga_controls` (recommended for built-in gamepad input)
- `parted` and `mkfs.exfat` from exfatprogs (required only to format SD2; the installer attempts to add missing packages on Debian)

Administrative operations use `sudo` when the manager is not running as root.

## Install the release package

The release contains two files:

```text
ROM-Splitter-1.0.0.zip
Install ROM Splitter.sh
```

1. Copy both files to the console's `/roms/tools` directory. This can be done by inserting SD1 into a computer, using SCP/SFTP, or using a file manager on the console.
2. Refresh or restart EmulationStation.
3. Open `Tools` and run `Install ROM Splitter`.
4. Wait for the success message.
5. Refresh or restart EmulationStation again.
6. Open `Tools > ROM Splitter`.

The one-file installer offers the bundled version or a ZIP selected from the same folder, allowing a rollback to a previous release. It shows installed and selected versions, asks before installation or same-version reinstallation, displays progress, and waits for acknowledgement on completion. If optional formatting tools cannot be installed (for example, while offline), it shows a notice and continues. On supported handhelds, its dialogs accept D-Pad/A/B controls. The bundled ZIP is checked against the installer's embedded checksum; a manually selected older ZIP receives a ZIP integrity check and a trust warning, so use only releases from a trusted source. Detailed output is saved to `/roms/tools/rom-splitter-install.log` when the installer is launched from that folder.

If rc17 exits before showing its menu on an exFAT SD1, install rc18 using its matching ZIP and installer; uninstalling rc17 first is unnecessary.

When ROM Splitter is already installed, the same installer also offers `Uninstall ROM Splitter`. It first safely disconnects any games currently bind-mounted from SD2 (the same routine used by `Unmount SD2` in the app, with an extra confirmation when games are actively bound), then removes only the Tools launchers, the boot service and the installed application copy. It never deletes ROM/game files on SD1 or SD2, and never formats SD2; the confirmation dialogs state this explicitly. Because the boot restoration service is removed, games stored on SD2 stop appearing in EmulationStation after the next reboot until ROM Splitter is reinstalled. The files themselves stay untouched on the card.

The bind registry and card profiles are kept separately at `/roms/tools/.rom-splitter-state`, so replacing or uninstalling the application does not erase that state. Existing state is copied from the old application directory on first run. When switching to or from a pre-rc17 release, the installer copies state between the old and new locations; it does not require symbolic links, which exFAT cannot provide.

On Debian, the installer attempts to install missing `parted` and/or `exfatprogs` packages through `apt-get`. If the handheld is offline or the package installation fails, ROM Splitter still installs; only the in-app SD2 formatting option remains unavailable until those tools are installed. The ZIP does not bundle a device-specific `.deb`.

The package installer verifies the ZIP checksum before extraction and installs the application at:

```text
/roms/tools/.rom-splitter
```

It creates launchers at:

```text
/roms/tools/ROM Splitter.sh
/opt/system/Tools/ROM Splitter.sh
```

It also installs the boot restoration service:

```text
/etc/systemd/system/roms2-manager.service
```

## Install from source

Copy or clone the project onto the console, then run:

```bash
chmod +x install.sh
./install.sh
```

The generated launchers point to the source directory, so do not move or delete that directory after installation.

## First safe test

1. Use an empty or expendable microSD card.
2. Start ROM Splitter from EmulationStation's Tools screen.
3. Open `Diagnostics` and confirm that the controller backend and SD1 information look correct.
4. Insert SD2 and open `Storage information`.
5. If SD2 is already exFAT and labeled `ROMS2`, select `Mount SD2`.
6. Move one small, nonessential, single-file game to SD2.
7. Launch the game from EmulationStation.
8. Reboot and launch it again to test boot-time mount restoration.
9. Restore the game to SD1 before testing larger batches.

Do not use `Prepare/format SD2` until device detection has been checked carefully.

## Prepare a new SD2 card

`Prepare/format SD2` performs the following destructive operation:

```text
create GPT partition table
create one exFAT partition
label the partition ROMS2
save its UUID
mount it at /roms2
```

The manager excludes detected system and ROM devices and asks for confirmation. Nevertheless, verify the displayed device name and capacity before confirming. All existing data on the selected device will be lost.

## Move games between cards

1. Open `Manage games`.
2. Select a system.
3. Use X to mark one or more games.
4. Press A to continue.
5. Select `Move`.
6. Review the game count, item count, total size and destination.
7. Confirm the operation.

SD1 games are moved to SD2; SD2 games are restored to SD1. A batch must contain games from only one storage location. The source is not removed until copying and verification succeed.

## Browse games by storage

Open `Manage games by storage`, then choose `SD1` or `SD2`. ROM Splitter displays only systems containing managed games on that card. After selecting a system, the normal checklist is reused but filtered to the selected storage.

The same operations remain available:

- An SD1 game can be moved to SD2 or permanently deleted.
- An SD2 game can be restored to SD1 or permanently deleted.
- Batch selection, logical CUE/M3U groups and PortMaster launcher/data-directory grouping work as in the standard game manager.

After moving or deleting the final game in a filtered system, the list is refreshed and that system disappears from the corresponding storage view.

## Permanently delete games

Select one or more games using the same workflow, then choose `Permanently delete`. ROM Splitter displays a second confirmation containing the game count, grouped item count and total size. Deletion cannot be undone.

Logical game groups are deleted together. For example, deleting a PortMaster launcher also deletes its detected data directory, while deleting a CUE or M3U entry also deletes its referenced members. Review the confirmation carefully.

## CUE and multidisc games

A `.cue` file and every local track referenced by its `FILE` statements are treated as one logical game. An `.m3u` playlist and every referenced disc or nested CUE set are also treated as one game.

```text
Final Fantasy VII.m3u
Final Fantasy VII (Disc 1).chd
Final Fantasy VII (Disc 2).chd
Final Fantasy VII (Disc 3).chd
```

Missing references, absolute paths and references escaping the current system directory are rejected before transfer.

## PortMaster games

In `/roms/ports`, a top-level launcher and its matching directory are grouped automatically:

```text
Celeste.sh + celeste/
Stardew Valley.sh + stardewvalley/
Half-Life.sh + half-life/
```

Matching ignores case, spaces, hyphens, underscores and punctuation. If more than one directory matches, ROM Splitter reports an ambiguity instead of guessing. A launcher without a matching directory remains an individual item.

When the names differ, ROM Splitter safely inspects path-related lines in the launcher, such as:

```bash
GAMEDIR="/roms/ports/tmntsr"
cd "$GAMEDIR"
```

Only the `.sh` launcher is displayed in the game list. The referenced data directory is hidden from the list, included in the total size, and copied or restored together with the launcher. Launcher scripts are parsed as text and are never executed during detection.

## Games copied directly to SD2

Files may be copied directly to SD2 using a computer, SCP/SFTP or a network share. Keep the same system layout used by SD1:

```text
/roms2/psx/New Game.chd
/roms2/dreamcast/Game.cue
/roms2/ports/Celeste.sh
/roms2/ports/celeste/
```

After inserting and mounting SD2:

1. Open ROM Splitter.
2. Select `Scan SD2 for new games`.
3. Review the number of linked items, conflicts and failures.
4. Refresh the EmulationStation game list if necessary.

New items are added to the SD2 manifest and bind-mounted at their matching `/roms` paths. If a real SD1 item already occupies a path, it is reported as a conflict and neither copy is changed. Hidden files, metadata/media directories and `/roms2/tools` are ignored.

## Diagnostics and repair

Use `Diagnostics` to inspect SD1, SD2, the configured card, manifest entry count and controller backend.

Use `Repair/rebuild bind mounts` when files exist on SD2 but are not visible under `/roms`. The boot restoration script can also be run manually:

If the registry was lost but empty placeholders remain under `/roms`, Repair offers to back them up under `/roms/tools/.rom-splitter-recovery.*` before rebuilding links. It never moves non-empty SD1 files or folders automatically; these remain conflicts for manual review. Keep a recovery backup until games have been tested.

```bash
sudo /roms/tools/.rom-splitter/boot/roms2-mount.sh
```

Logs are stored at:

```text
/roms/tools/.rom-splitter/logs/roms2-manager.log
```

## Safely remove SD2

Close any running game stored on SD2, open ROM Splitter, and select `Safely unmount SD2`. Remove the card only after the success message. Games stored on SD2 remain unavailable until the card is reinserted and mounts are rebuilt.

## Switch between SD2 cards

Each SD2 keeps its own `.roms2-manifest.tsv`, and ROM Splitter stores a matching local profile identified by the filesystem UUID.

1. Close every running game from SD2.
2. Select `Activate/switch SD2 card`.
3. Wait until the current card is reported as safely deactivated.
4. Remove it and insert the desired card while the confirmation dialog remains open.
5. Choose `Yes` to mount the inserted card and rebuild its links.
6. Review the number of links, conflicts and missing items reported by ROM Splitter.

Never physically replace a mounted card. A real file or non-empty directory already present at the same SD1 path is treated as a conflict and is never overwritten or hidden. Games copied manually to a new card can be registered afterward using `Scan SD2 for new games`.

## Update

Copy the new ZIP and its matching `Install ROM Splitter.sh` into `/roms/tools`, then run the installer again. Existing configuration and SD2 data are preserved. Always use the installer distributed with that exact ZIP because it contains the expected package checksum.

## Uninstall

Run `Install ROM Splitter.sh`, choose `Uninstall ROM Splitter`, and confirm. This option remains available even if no release ZIP is beside the installer. It safely disconnects active SD2 game links, removes both launchers, the boot service, and the hidden application directory (including its local settings and logs). It never deletes ROM/game files or the manifest stored on SD2. Games physically stored on SD2 stop appearing under `/roms` until ROM Splitter is installed again and its links are rebuilt.

## Demo mode

On a desktop Linux system, preview the UI and simulated transfers without root access or real storage devices:

```bash
chmod +x roms2-manager.sh
./roms2-manager.sh --demo
```

Demo files are created under `/tmp/roms2-manager-demo`. Formatting is disabled. Delete that directory to reset the demo.

## Build a release

On the development computer:

```bash
chmod +x scripts/build-release.sh
./scripts/build-release.sh
```

The generated files are placed in `dist/`. Update `VERSION` before building a new release.

## Internal storage layout

SD2 stores the persistent bind manifest at:

```text
/roms2/.roms2-manifest.tsv
```

At boot, `roms2-manager.service` mounts the configured SD2 by UUID and recreates every registered bind mount. The absence of SD2 does not prevent normal SD1 startup.

## Experimental hybrid mounts

Set `ROMS2_HYBRID=1` in the installed `config/roms2.conf` and restart with the card inserted. The default is off. Set it to 0 and restart to return to individual binds before downgrading.

Activation can bind an entire system if SD1's directory is empty or absent and SD2 contains at least eight direct regular files matching the manifest exactly. Hidden extras, subdirectories, duplicate entries, missing files and local media prevent grouping. Tools, ports, BIOS, saves, backup and themes are excluded. Mixed systems keep per-item binds.

With hybrid mode enabled, set `ROMS2_ES_METADATA=1` to allow manifest-listed directories and extra `gamelist.xml`, `gamelist.xml.old`, `images` and `media` entries. Other extras still prevent grouping.

**New files written through a grouped directory go to SD2.** This includes saves, screenshots and frontend metadata. Such extras can prevent grouping next time and remain on SD2 outside the manifest. Use separate save storage or keep hybrid mode disabled when games write beside ROMs. Review extra files before disabling. Maintenance expands grouped binds to individual mounts, which can take time. Close games first. Boot or reactivate the card to regroup.

Run `bash tests/hybrid.sh` for planner checks. In a disposable Linux VM as root, run `unshare -m --propagation private bash tests/hybrid.sh --vm` for real bind mounts with temporary data.

## SD2 insertion after boot (experimental)

Install using the matching installer and ZIP. The installer adds a udev rule and a systemd template. Both require the system's udev, systemd and flock. Safe removal requires fuser. An exFAT partition add event can activate the registered, unique ROMS2_UUID. Only a matching inserted device is accepted. A systemd timer checks every 30 seconds for a registered card. Safe eject suspends polling until a new insert event, manual detection or reboot. Use Detect SD2 now if the kernel misses reinsertion. A missing card at boot is normal.

While the manager holds the storage lock, use **D — Detect SD2 now**. Detection retries enumeration five times at one-second intervals. Manual detection also accepts a unique ROMS2 label. Never remove an active card. Close games, choose **Safely unmount SD2**, and wait for confirmation. Use **Activate/switch** to change cards. Automatic insertion never switches cards or restarts the frontend. Open the manager and exit to request a list refresh after automatic activation. A volume already mounted elsewhere must first be safely unmounted.

Run `bash tests/insert.sh` for simulated discovery. In a disposable Linux VM only, run `unshare -m --propagation private bash tests/insert.sh --vm` or `unshare -m --propagation private bash tests/stress-vm.sh 5000` (also accepts 10000). These tests simulate card detection and use real game bind mounts.

### Interrupted copies
Retry the same transfer. The original stays in place during copying. A verified copy is published without replacing an existing destination. A retry starts over and can reclaim a recorded partial file matching the source prefix. Inspect hidden .romsplitter.*.partial directories manually for interrupted folders or conflicts. Keep both copies if interrupted during finalization.
