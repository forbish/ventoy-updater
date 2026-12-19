# Weekly updates

[Back to the quick start](../README.md)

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
sudo "$updater" --install
sudo journalctl -t ventoy-updater
```

The weekly root job runs Sunday at 03:25 in the host timezone. It skips unmounted sticks, verifies partition identity and follows **live** sources. It uses the system PATH and default state directory. Settings from your interactive shell are not copied into the job. Use a self-contained manifest with host paths and sources that can run unattended. Reinstall the job after changing the path or upgrading an older script. The installer updates only its own partition-specific entry in `/etc/cron.d/ventoy-refresh-<PARTUUID>`. To retire it, verify the managed header and remove that entry.

## Windows

Run `.\ventoy-updater.ps1 -Install` from a stable host directory. Task Scheduler runs `-Update` on Sundays at 03:25 as the signed-in account. The task follows the recorded partition GUID across drive-letter changes. Use a persistent Python installation. Remove the corresponding `ventoy-refresh-<GUID>` task to stop updates.

## Bootloader updates

On Linux, `sudo ./ventoy-updater -u -n` inspects Ventoy without writing the bootloader. `sudo ./ventoy-updater -u` updates it after the images succeed. The weekly cron job does the same.

These commands require a writable USB with the standard two-partition GPT layout, 512-byte logical sectors and a 32 MiB `VTOYEFI` partition. The update checks the official Linux package SHA-256, compares the enrollment certificate and locks the disk before unmounting it. It saves the first MiB and EFI partition, runs the update and verifies disk identity, layout, version, certificate, Secure Boot support and policy before retiring recovery files.

If the certificate changes, review the new trust requirement before proceeding. If an update fails after backup, preserve `boot-recovery/` in the partition’s host state. Review `identity.txt`, `SHA256SUMS`, `update.log` and any saved images before attempting repair. The updater blocks another bootloader update while recovery evidence exists. It does not automatically rewrite raw sectors on failure.
