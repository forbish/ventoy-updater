# Running the updater

[Quick start](../README.md)

`--update` (`-u`) checks the manifest, tools, space and drive identity before replacing images. Add `--dry-run` (`-n`) to preview. Use `--deploy` (`-d`) for [weekly scheduling](automation.md). The [sh-helpers](../sh-helpers) switches are `-V` for progress, `-D` for diagnostics, `-v` for version and `-h` for help.

Use `-g` to [choose images](images.md) or `-i` for [first-time Linux installation](provisioning.md#initialize-a-new-stick). The installer erases the selected disk after confirmation.

## Choose a stick

A host copy looks for one mounted GPT USB with an exFAT data partition and a `VTOYEFI` sibling. With multiple matches, identify the data partition by model, serial and GPT partition ID. Pass both its mountpoint and ID to the updater.

```sh
lsblk -o NAME,MODEL,SERIAL,FSTYPE,PARTUUID,MOUNTPOINTS
printf 'Verified data partition ID: '
read -r id
sudo ./ventoy-updater -u -n /mnt/ventoy-usb "$id"
```

Remove `-n` to apply. A privileged Linux host checks Ventoy too. The script never prompts for elevation. Use the same account and state directory on subsequent runs. A regular user needs write access to the media and lock directory. The default user state directory is `~/.local/state/ventoy-refresh` or the equivalent under `XDG_STATE_HOME`.

## Run from the USB

You can carry the same Linux updater on the large exFAT partition. For a manual run, verify the files against your trusted checkout and use an ordinary user with write access to the mount and `/run/lock`. Never run a writable USB copy with sudo. Secure Boot does not authenticate scripts or manifests on the data partition.

Copy the following files from the same revision to the root of the mounted data partition. Review your private manifest first. The destination filenames must match the files you want to maintain. Leave the lockfile on the host.

```sh
usb=/mnt/ventoy-usb
mountpoint -q "$usb" || exit 1
cp -i ventoy-updater ventoy-manifest.py sh-helpers sh-helpers.LICENSE LICENSE ventoy-manifest.yaml "$usb/"
```

The portable updater selects the stick containing the command, even with other sticks connected. Use a verified copy as a regular user.

```sh
sh "$usb/ventoy-updater" -u -n
sh "$usb/ventoy-updater" -u
```

Keep cron, lockfiles and bootloader maintenance on the trusted host. If migrating, resolve pending recovery before retiring old files. Existing image-only cron jobs keep their behaviour until you run `--deploy` again.

## macOS

The experimental macOS adapter uses `diskutil` and `ventoy-macos.py` beside the updater. Install GNU coreutils, findutils, GNU sed, jq and Python 3 with PyYAML available to `python3 -I`. With Homebrew, ensure the GNU `gnubin` directories are on PATH if you use a custom prefix.

```sh
brew install coreutils findutils gnu-sed jq
python3 -m venv .venv
. .venv/bin/activate
python3 -m pip install PyYAML
sh ./ventoy-updater -u -n
```

This adapter has automated tests using sample disk metadata. Native hardware testing remains outstanding. Use Linux for cron, bootloader updates and provisioning.

## Windows

Run the PowerShell script from a trusted host directory with the parser and manifest. Use `-DriveLetter I` to select one stick or `-PartitionId` with a recorded GUID. Use `-Python` to specify an interpreter with PyYAML. The built-in `-Verbose` and `-Debug` switches add diagnostics.

```powershell
Get-Partition -DriveLetter I | Format-List DiskNumber,PartitionNumber,Guid
.\ventoy-updater.ps1 -Update -DryRun -DriveLetter I
.\ventoy-updater.ps1 -Update -DriveLetter I
```

Windows can refresh direct images from sums, sidecars, GitHub, local and pinned sources, reviewed Server Eval releases and Windows 11 in `download: iso` mode with `VENTOY_WINDOWS11_ISO`. It leaves legacy files alone. Use Linux for conversions, resume across runs and automatic removal of verified legacy files.

For converted Talos or Windows 11 ESD images, [prepare a reference set on Linux](provisioning.md) first. Then run `-Update -Locked -Reference G:\` with the matching host lockfile. Add `-DryRun` to preview. Weekly tasks follow live sources and cannot perform conversions.
