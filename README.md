![A light blue USB drive riding a swirl of wind shaped like a refresh arrow](assets/ventoy-updater.svg)

# Ventoy Updater

Keep a Ventoy USB current from a [YAML manifest](ventoy-manifest.yaml.example). Check available versions, verify downloads on the host and copy only the images that need updating. Use a lockfile to reproduce a tested set on other sticks.

| Task | Linux | Windows |
| --- | --- | --- |
| Validate a manifest and check prerequisites | `--validate`, `--doctor` | `Validate`, `Doctor` |
| Compare or refresh existing media | `--check`, `--apply` | `Check`, `Apply` |
| Record or replay exact files | `--write-lock`, `--locked` | `WriteLock`, `-Locked` |
| Convert raw disks to QCOW2 or Windows ESD to ISO | Yes | Replay Linux outputs with a lock |
| Initialize a USB, update Ventoy or install cron | Yes | Use Linux |

**Use a trusted host for automated, privileged and locked runs.** Start with a read-only check. Use `--init --erase` only on a disk you intend to erase. Ordinary image updates leave unrelated files alone. Removing a source stops managing that image and leaves the file on the stick.

This is an independent project. It includes no operating system images or Ventoy binaries. Obtain them under their publishers’ terms.

[Linux](#linux-command-line) · [Windows](#windows-command-line) · [Manifest](#configure-a-manifest) · [Secure Boot](#secure-boot) · [Recovery](#space-and-recovery) · [Replication](#reproduce-a-verified-image-set) · [Cron](#install-pve-cron-and-update-ventoy)

## Linux command line

Run from a trusted copy of the project directory. Keep `ventoy-updater`, `sh-helpers` and `ventoy-manifest.py` together. On Debian or Proxmox VE (PVE), start with the following commands. Copy the example only if you have no manifest.

```sh
sudo apt-get install ca-certificates curl jq python3-yaml util-linux
test -e ventoy-manifest.yaml || cp ventoy-manifest.yaml.example ventoy-manifest.yaml
./ventoy-updater --help
./ventoy-updater --validate
lsblk -o NAME,TRAN,SIZE,MODEL,SERIAL,FSTYPE,UUID,PARTUUID,MOUNTPOINTS
```

Use the GPT `PARTUUID` of the **large exFAT data partition**. Record it once after confirming the physical disk. Some drives share a filesystem UUID. Mount by `PARTUUID` at a stable path such as `/mnt/ventoy-usb`. Only read-only `--check` accepts a short exFAT UUID.

```sh
printf 'Expected GPT data partition ID: '
read -r PARTUUID
./ventoy-updater --check /mnt/ventoy-usb "$PARTUUID"
```

The executable uses POSIX shell syntax and requires a shell with 64-bit arithmetic. Tests cover Dash, Bash, Bash in POSIX mode, BusyBox ash and zsh with and without sh emulation. The updater selects sh semantics when launched under native zsh. Incompatible integer arithmetic or pattern handling stops startup. Use `dash ./ventoy-updater --help` if your default shell fails this check.

**Linux utilities still matter.** Use GNU coreutils and findutils, awk, grep, sed, diffutils, util-linux and Python 3 with PyYAML available to `python3 -I`. Minimal BusyBox installations need extra packages. Disk setup and bootloader maintenance also need Linux block-device tools, tar, gzip and xz. Initialization requires `parted` and `dosfstools`. See [Windows and VM images](#windows-and-vm-images) for conversion dependencies.

Choose one action. Put flags before both operands or after both. With two operands and no action the updater runs `--check`.

| Action | Purpose |
| --- | --- |
| `--validate` | Check the manifest without a USB |
| `--doctor [MOUNTPOINT PARTUUID]` | Check the host and optionally the mounted volume |
| `--check`, `-c` | Compare managed images without modifying them |
| `--apply`, `-a` | Stage, verify and replace managed images |
| `--write-lock` | Record a verified set of installed files |
| `--install-cron` | Install or update a weekly job for this partition |
| `--check-ventoy`, `--update-ventoy` | Inspect or upgrade the bootloader |
| `--init` | Preview whole-disk setup by USB device ID |

Use `--locked` (`-l`) with check, apply or initialization. Use `--with-bootloader` with apply or cron installation. Only `--init` accepts `--erase`. Use `--verbose` (`-V`) for progress or `--debug` (`-D`) for additional diagnostics on stderr. Use `--version` (`-v`) and `--help` (`-h`) without a manifest.

### Portable Linux refresh

You can carry the same Linux updater on the large exFAT partition. For a manual run, verify the files against your trusted checkout and use an ordinary user with write access to the mount and `/run/lock`. Never run a writable USB copy with sudo. Secure Boot does not authenticate scripts or manifests on the data partition.

Copy the following files from the same revision to the root of the mounted data partition. Review your private manifest first. The destination filenames must match the files you want to maintain. Leave the lockfile on the host.

```sh
usb=/mnt/ventoy-usb
mountpoint -q "$usb" || exit 1
cp -i ventoy-updater ventoy-manifest.py sh-helpers sh-helpers.LICENSE LICENSE ventoy-manifest.yaml "$usb/"
```

Use the verified data partition ID from the Linux instructions. Running through `sh` works on a `noexec` mount. Use the same private host state directory for every run by that account.

```sh
export VENTOY_REFRESH_STATE_DIR="$HOME/.local/state/ventoy-refresh"
mkdir -p -m 700 "$VENTOY_REFRESH_STATE_DIR"
sh "$usb/ventoy-updater" --doctor "$usb" "$PARTUUID"
sh "$usb/ventoy-updater" --check "$usb" "$PARTUUID"
# After reviewing the proposed changes
sh "$usb/ventoy-updater" --apply "$usb" "$PARTUUID"
```

When migrating from an older refresh script, resolve pending transactions first. Verify the new copy and manifest before retiring the old pair. Replace any existing scheduled invocation using [the host installation](#install-pve-cron-and-update-ventoy). Portable runs do not install cron or change the boot partition. Keep local artifacts on the host and use absolute paths in a portable manifest.

## Windows command line

Use PowerShell 7.3 or later, Windows Storage cmdlets, `curl.exe` and Python 3 with PyYAML. Keep `ventoy-updater.ps1` and `ventoy-manifest.py` beside the host manifest. Pass `-Python` with the path to a virtual environment’s Python executable if needed. With uv, try `uv run --no-project --with pyyaml pwsh -NoProfile -File .\ventoy-updater.ps1 Validate`.

```powershell
if (!(Test-Path .\ventoy-manifest.yaml)) {
    Copy-Item .\ventoy-manifest.yaml.example .\ventoy-manifest.yaml
}
.\ventoy-updater.ps1 Validate
.\ventoy-updater.ps1 Doctor
Get-Partition -DriveLetter I | Format-List DiskNumber,PartitionNumber,Guid
Get-Partition -DriveLetter I | Get-Disk | Format-List Number,FriendlyName,BusType,SerialNumber
```

Substitute the actual drive letter for `I`. Confirm disk identity and record the expected GPT partition GUID. Windows requires partition 1 on an exFAT, GPT USB disk. Reuse the expected GUID even if the drive letter changes.

```powershell
$id = [guid](Read-Host 'Expected GPT data partition GUID')
.\ventoy-updater.ps1 Doctor -DriveLetter I -PartitionId $id
.\ventoy-updater.ps1 Check -DriveLetter I -PartitionId $id
```

After reviewing the comparison, update the stick and optionally record its verified contents.

```powershell
.\ventoy-updater.ps1 Apply -DriveLetter I -PartitionId $id
.\ventoy-updater.ps1 WriteLock -DriveLetter I -PartitionId $id
```

Windows can refresh direct images from sums, sidecars, GitHub, local and pinned sources, reviewed Server Eval releases and Windows 11 in `download: iso` mode with `VENTOY_WINDOWS11_ISO`. It leaves legacy files alone. Use Linux for conversions, resume across runs and automatic removal of verified legacy files.

**For Talos or Windows 11 ESD**, prepare the reference and write its lock on Linux first. Windows can then compare or replay that set. `-Reference` defaults to `VENTOY_LOCK_SOURCE` and is used only with `-Locked`. Supply a directory containing the exact converted outputs for missing or changed images.

```powershell
.\ventoy-updater.ps1 Validate -Locked
.\ventoy-updater.ps1 Doctor -Locked
.\ventoy-updater.ps1 Check -Locked -DriveLetter I -PartitionId $id
.\ventoy-updater.ps1 Apply -Locked -DriveLetter I -PartitionId $id -Reference G:\
```

## Configure a manifest

Use portable filenames. Windows device names such as `NUL.iso`, `COM1.img` and `AUX.backup.iso` are rejected on both platforms, including legacy names.

Edit the Git-ignored `ventoy-manifest.yaml` beside the command. Each key under `sources` enables one image. Use `{}` for preset defaults. For example, this creates a mixed set with an installer and a VM disk.

```yaml
version: 2
sources:
  proxmox-ve: {}
  debian-13-cloud:
    file: Debian 13 cloud.qcow2
```

| Built-in source | Release and verification |
| --- | --- |
| `proxmox-ve` | Proxmox VE installer from the publisher’s SHA-256 list |
| `debian-13-cloud` | Debian 13 generic AMD64 QCOW2 from the publisher’s SHA-512 list |
| `alpine-3-25-cloud` | Alpine 3.25 x86-64 cloud-init QCOW2 with a SHA-512 sidecar |
| `talos-amd64` | Stable Talos AMD64 raw image with a release asset SHA-256, converted to QCOW2 |
| `windows-11-amd64` | Windows 11 x64 US English from an ESD by default, or a direct ISO |
| `windows-server-2025-eval` | Server 2025 Eval x64 US English with a reviewed filename and SHA-256 |

**Layout is automatic.** On empty media, ISO-only sets go in the root. A manifest with IMG or QCOW2 files uses `iso-files/` for ISO and IMG files and `qcow2-files/` for VM disks. Existing flat, split and older `ISO/Managed` and `Cluster/Managed` layouts are preserved. QCOW2 files are for import into a VM host.

### Source settings

Use lowercase names with digits and hyphens. Provide at least one source. Set `file` to override the destination filename while retaining a preset’s extension. Use a filename starting with an ASCII letter or digit, ending in `.iso`, `.img` or `.qcow2` and containing at most 255 ASCII characters including the extension. Allowed punctuation comprises spaces, periods, underscores, parentheses, plus signs, ampersands, apostrophes and hyphens. Keep names unique across sources, including legacy names and differences in case.

To migrate a file, add `legacy` with `file` and `sha`, the full old digest using the source algorithm. Linux adopts the old copy only when both the recorded and current digest match it. It removes a superseded file only when it matches the approved old digest. Avoid renaming destinations during recovery.

Windows 11 also accepts `download`. Server Eval requires `selector` and `approved-sha256`. For custom images use `provider` and `file` plus the fields below. Quote lowercase hexadecimal digests. All manifest URLs must use HTTPS.

| Provider | Additional required keys | Optional keys |
| --- | --- | --- |
| `local` | `path`, `approved-sha256` | `legacy` |
| `pinned` | `url`, `approved-sha256` | `legacy` |
| `sums`, `sidecar` | `base`, `selector` as a filename pattern | `index`, `sha` (256 or 512), `transform`, `legacy` |
| `github` | `base` ending in `/releases/download`, `index` for the latest release API, `selector` as an exact asset name | `transform`, `legacy` |

Relative local paths resolve beside the manifest. A `sums` source defaults to `SHA256SUMS` under its base URL, or `SHA512SUMS` with `sha: 512`. A `sidecar` source reads an HTML directory listing and expects `.sha256` or `.sha512` beside the image, containing a single digest with an optional matching filename. Use simple anchored regular expressions such as `'^tool-[0-9.]+[.]iso$'` for selectors. Linux uses awk and PowerShell uses .NET regular expressions.

GitHub releases must use stable `vX.Y.Z` tags and publish asset SHA-256 digests. Use `transform: qcow2` only for zstd-compressed raw disks with a QCOW2 destination. The [example manifest](ventoy-manifest.yaml.example) includes more providers.

## Secure Boot

For an existing stick, confirm Ventoy was installed with Secure Boot support. On the exFAT data partition the updater requires `ventoy/ventoy.json` to contain this exact single line, with an optional LF or CRLF ending and no byte order mark.

```json
{"control":[{"VTOY_SECURE_BOOT_POLICY":"1"}]}
```

The commands reject other formats, including extra plugin settings. Back up an existing configuration before changing it. Linux initialization writes the policy for you. The file is writable, so check the stick again after lending it out.

Test on each target with Secure Boot enabled.

1. Select the USB’s UEFI boot entry. If MokManager opens, enroll the Ventoy key only if you approve the trust change on this machine. Choose **Enroll key from disk** → **VTOYEFI** → `ENROLL_THIS_KEY_IN_MOKMANAGER.cer`, review the certificate and reboot. If firmware blocks the loader before MokManager, record the error and check the machine’s third-party UEFI CA policy.
2. In Ventoy 1.1.19, open **F5 Tools** → **Check plugin json configuration** → **Check global control plugin configuration**. Confirm `VTOY_SECURE_BOOT_POLICY: 1`.
3. Boot each intended ISO in **normal mode**. A security violation at this step means the selected boot path failed verification. Check the image and its signing chain before proceeding.

Firmware, enrollment and ISO support vary. Passing the file checks alone cannot establish boot compatibility. See [Ventoy’s Secure Boot guide](https://www.ventoy.net/en/doc_secure.html) and [policy and mode limits](https://github.com/ventoy/Ventoy/blob/v1.1.19/SecureBoot.md).

## Check the host

Run diagnostics as the account that will perform the refresh. The second command also checks the mounted exFAT volume, partition identity, strict policy, space and pending recovery.

```sh
sudo ./ventoy-updater --doctor
sudo ./ventoy-updater --doctor /mnt/ventoy-usb "$PARTUUID"
```

These checks leave media unchanged. They check tools, configured local inputs and minimum space. A local Windows retail ISO still requires an online Microsoft checksum lookup. Publisher availability, final sizes and bootloader compatibility are checked separately during operation.

## Refresh an existing stick

```sh
sudo ./ventoy-updater --check /mnt/ventoy-usb "$PARTUUID"
sudo ./ventoy-updater --apply /mnt/ventoy-usb "$PARTUUID"
```

Review the comparison before running the second command. Updates are per image. A failure on a later image leaves already verified replacements in place. Use the same account, state directory and mountpoint across retries. After a successful run, unmount or safely eject the drive before unplugging it.

### Windows and VM images

- **Talos and custom QCOW2 conversions** require `zstd` and `qemu-img` (`qemu-utils` on Debian). The Linux converter limits raw expansion to 6 GiB and verifies the converted disk against the raw bytes.
- **Windows 11 ESD** is the default. Install `libarchive-tools`, `openssl`, `wimtools` and `xorriso` on Debian. The updater verifies Microsoft’s catalog before selecting an en-US AMD64 consumer ESD. It tries HTTPS first. Only approved Microsoft delivery URLs can fall back to HTTP, with the expected size and SHA-256 obtained independently. The converter checks the AMD64 setup and installation indexes. The resulting ISO has its own digest.
- **Windows 11 direct ISO** uses `windows-11-amd64: {download: iso}`. Supply a local file via `VENTOY_WINDOWS11_ISO` or, on Linux, a fresh Microsoft URL via `VENTOY_WINDOWS11_URL`. The updater compares the ISO with the published English x64 hash. Clear those variables before returning to ESD mode. The optional `VENTOY_WINDOWS11_ESD` override (`1` or `0`) changes the resolved manifest, including the lock fingerprint.
- **Windows Server 2025 Eval** requires an exact release filename and a reviewed SHA-256. If Microsoft changes the redirect, review both before updating the manifest. See [Windows 11 downloads](https://www.microsoft.com/en-us/software-download/windows11) and [Server 2025 Evaluation](https://www.microsoft.com/en-us/evalcenter/download-windows-server-2025).

Use a license matching the edition you install. See [Microsoft’s activation guidance](https://support.microsoft.com/en-us/windows/activation/activate-windows).

### Space and recovery

Both commands verify the staged file and the copy on the USB before publishing it. If the drive cannot hold both versions, the updater verifies a host backup before reclaiming the old file. Leave room on the host for the largest source, conversion work, any rollback and headroom. Allow 512 MiB of USB headroom. Linux reserves another 14 GiB for QCOW2 or 24 GiB for ESD conversion.

**Linux.** Scratch defaults to `/tmp` and state to `/var/lib/ventoy-refresh/<PARTUUID>`. Set `TMPDIR` or `VENTOY_REFRESH_STATE_DIR` to use different host paths. Keep per-partition state private to the updater account. Retry `--apply` to process pending image recovery before publisher discovery. Preserve the evidence if the original disk, content or backup cannot be verified. Inspect unrecognized `.part` files before moving them aside.

If `/tmp` is a small RAM filesystem, set `TMPDIR` to a disk-backed host directory with enough room for the download and conversion.

**Retry limits on both platforms.** A growing interrupted download gets up to three range resumes in one run. A stalled transfer stops. A completed file with the wrong digest or size, a failed USB copy or a USB digest mismatch gets one fresh staging attempt after cleanup and successful recovery. Each fresh attempt uses the original approved digest. Failed safety checks and pending recovery block replacement.

If an image transaction ultimately fails, check `ventoy-updater.log` at the root of the data partition. It records a UTC timestamp, filename, attempt count and reason without signed URLs. The log is best effort. Check host stderr or the cron journal for discovery errors, failed identity checks, unavailable media and detailed diagnostics. A USB log is writable by anyone with access to the stick.

**Linux resume across runs.** By default, failed downloads are discarded. Set `VENTOY_REFRESH_RESUME=1` to retain owned, interrupted downloads in state. Retry with the same setting, source and checksum. Only missing bytes are charged against the state filesystem, plus conversion space if it also holds scratch.

**Windows.** Keep scratch and `%LOCALAPPDATA%\ventoy-updater\state\<partition GUID>` on the host. Reconnect the same stick and run `Apply` as the original user. Recovery validates the partition GUID, disk `UniqueId` and policy before selecting a layout or contacting publishers. The drive letter and disk number may change. `Doctor` with a drive, `Check` and `WriteLock` report pending recovery. If identity is uncertain, the destination changed or the backup fails verification, preserve `pending.json` and its rollback files for inspection.

## Reproduce a verified image set

Once the reference stick is current and tested, record the managed files in `ventoy-manifest.lock.json`. Check the reference and target IDs separately.

```sh
sudo ./ventoy-updater --write-lock /mnt/ventoy-reference "$REFERENCE_PARTUUID"
sudo VENTOY_LOCK_SOURCE=/mnt/ventoy-reference \
  ./ventoy-updater --apply --locked /mnt/ventoy-usb "$TARGET_PARTUUID"
sudo ./ventoy-updater --check --locked /mnt/ventoy-usb "$TARGET_PARTUUID"
```

Keep the lock and manifest together on the host. The lock records the resolved manifest fingerprint, ordered filenames, sizes and source and output digests. It covers managed files only. It does not clone a disk, its identifiers or the Ventoy bootloader. Generate a new lock explicitly after changing the resolved set. Never import an unverified lock from a USB.

Locked replay skips image release discovery. `VENTOY_LOCK_SOURCE` can point to a reference stick or host folder containing exact copies. Missing converted images require the converted outputs. For direct Windows ISOs you can also use `VENTOY_WINDOWS11_ISO`. Other direct downloads can reuse the recorded HTTPS URL while the publisher still serves the exact bytes. Keep copies of short-lived downloads. To provision another stick, combine `--init --locked` with the reference directory and review the erase instructions below.

Linux keeps conversion receipts in host state and ignores old USB `.source` and `.source.part` files. If you have a trusted lock, run `--apply --locked` once on a new host to verify existing files and restore receipts without rebuilding. Without trusted receipts or a lock, use a live `--apply` to rebuild conversions before recording a lock.

## Initialize a new stick

On Linux, select a whole USB disk with 512-byte logical sectors. Use its stable `/dev/disk/by-id/usb-*` symlink and leave all partitions unmounted. Create an empty mountpoint. Preview the operation and check the printed device, size and serial.

```sh
ls -l /dev/disk/by-id/usb-*
printf 'Verified whole-disk USB symlink: '
read -r USB_BY_ID
sudo mkdir -p /mnt/ventoy-usb
sudo ./ventoy-updater --init /mnt/ventoy-usb "$USB_BY_ID"
```

**The next command erases the selected USB.** Proceed only after checking the preview and backing up everything you need.

```sh
sudo ./ventoy-updater --init --erase /mnt/ventoy-usb "$USB_BY_ID"
```

Before erasure the updater checks tools, minimum scratch space, local source hashes and the Ventoy release package. Locked setup verifies the lock and available reference files and skips conversion requirements. Remote availability and final space needs can still change.

The updater takes an exclusive advisory lock on the whole USB, rechecks its identity and installs GPT Ventoy with Secure Boot support. It then verifies the partitions, mounts exFAT, writes the strict policy and applies the manifest. Record the new `PARTUUID`. See the [Ventoy installation guide](https://www.ventoy.net/en/doc_start.html).

If the disk is busy, close other disk tools and recheck the device before proceeding. If setup stops during partitioning or formatting, inspect the resulting disk layout before any further write. If only an image download failed after installation, retry with `--apply` and the new partition ID. Do not repeat the erase.

## Install PVE cron and update Ventoy

On a Linux host with cron, `/etc/cron.d`, systemd and journald, install trusted copies in a dedicated directory. Root must control the directory, its ancestors and the files, with no group or other write access. Keep the mountpoint and installation paths free of spaces. On upgrade, install the matching helper and parser before the executable. Preserve the private manifest and lock.

```sh
sudo install -d -m 0755 /usr/local/lib/ventoy-updater
sudo install -m 0644 sh-helpers ventoy-manifest.py /usr/local/lib/ventoy-updater/
sudo install -m 0755 ventoy-updater /usr/local/lib/ventoy-updater/
# First installation only
sudo install -m 0600 ventoy-manifest.yaml /usr/local/lib/ventoy-updater/
```

Relative local image paths now resolve beside the installed manifest. Make sure the intended volume is mounted and that root can read the configured files.

```sh
updater=/usr/local/lib/ventoy-updater/ventoy-updater
sudo "$updater" --doctor /mnt/ventoy-usb "$PARTUUID"
sudo "$updater" --install-cron /mnt/ventoy-usb "$PARTUUID"
sudo journalctl -t ventoy-updater
```

The weekly root job runs Sunday at 03:25 in the host timezone. It skips unmounted sticks, verifies partition identity and follows **live** sources. It uses the system PATH and default state directory. Settings from your interactive shell are not copied into the job. Use a self-contained manifest with host paths and sources that can run unattended. Reinstall the job after changing the path or upgrading an older script. The installer updates only its own partition-specific entry in `/etc/cron.d/ventoy-refresh-<PARTUUID>`. To retire it, verify the managed header and remove that entry.

### Bootloader updates

```sh
sudo "$updater" --check-ventoy /mnt/ventoy-usb "$PARTUUID"
sudo "$updater" --update-ventoy /mnt/ventoy-usb "$PARTUUID"
```

These commands require a writable USB with the standard two-partition GPT layout, 512-byte logical sectors and a 32 MiB `VTOYEFI` partition. The update checks the official Linux package SHA-256, compares the enrollment certificate and locks the disk before unmounting it. It saves the first MiB and EFI partition, runs the update and verifies disk identity, layout, version, certificate, Secure Boot support and policy before retiring recovery files.

If the certificate changes, review the new trust requirement before proceeding. If an update fails after backup, preserve `boot-recovery/` in the partition’s host state. Review `identity.txt`, `SHA256SUMS`, `update.log` and any saved images before attempting repair. The updater blocks another bootloader update while recovery evidence exists. It does not automatically rewrite raw sectors on failure.

After testing on spare hardware, you can add `--with-bootloader` to `--apply` or `--install-cron`. Bootloader maintenance runs after image refresh. Rerun the installer without the option to return to image-only updates.

## Regression tests

On Linux run `sh tests/run.sh` for syntax checks, ShellCheck, the full offline shell matrix and PowerShell tests when `pwsh` is available. On Windows run `pwsh -NoProfile -File tests/windows.ps1`. The suites use temporary files and simulated media discovery. They require no USB or full-sized images.

The [contribution guide](CONTRIBUTING.md) lists dependencies, single-shell commands and the separate privileged exFAT and cron integration test. Test firmware enrollment and actual installers on representative hardware.

## Project information

See the [security policy](SECURITY.md) for private reporting and the [MIT licence](LICENSE) for the project code. The bundled [sh-helpers](sh-helpers) library has its own [MIT licence](sh-helpers.LICENSE).
