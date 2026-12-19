# Copying a tested set or preparing a blank stick

[Back to the quick start](../README.md)

Skip this guide for routine updates. A lock records the exact versions you tested so you can put them on another stick even after a new release appears.

## Reproduce a verified image set

Once the reference stick is current and tested, record the managed files in `ventoy-manifest.lock.json`. Check the reference and target IDs separately.

```sh
sudo ./ventoy-updater --write-lock /mnt/ventoy-reference "$REFERENCE_PARTUUID"
sudo VENTOY_LOCK_SOURCE=/mnt/ventoy-reference \
  ./ventoy-updater --apply --locked /mnt/ventoy-usb "$TARGET_PARTUUID"
sudo ./ventoy-updater --check --locked /mnt/ventoy-usb "$TARGET_PARTUUID"
```

Keep the lock and manifest together on the host. The lock records the resolved manifest fingerprint, ordered filenames, sizes and source and output digests. It covers managed files only. It does not clone a disk, its identifiers or the Ventoy bootloader. Generate a new lock explicitly after changing the resolved set. Never import an unverified lock from a USB.

Locked replay skips image release discovery. `VENTOY_LOCK_SOURCE` can point to a reference stick or host folder containing exact copies. Missing converted images require the converted outputs. For direct Windows ISOs you can also use `VENTOY_WINDOWS11_ISO`. Other direct downloads can reuse the recorded HTTPS URL while the publisher still serves the exact bytes. Keep copies of short-lived downloads. To provision another stick, combine `ventoy-updater --install --locked` with the reference directory and review the erase instructions below.

Linux keeps conversion receipts in host state and ignores old USB `.source` and `.source.part` files. If you have a trusted lock, run `--apply --locked` once on a new host to verify existing files and restore receipts without rebuilding. Without trusted receipts or a lock, run `--update` to rebuild conversions before recording a lock.

## Initialize a new stick

Run `sudo ./ventoy-updater -i` from a trusted Linux checkout to choose a USB. Create an empty mountpoint such as `/mnt/ventoy-usb` first. If the manifest is missing, the installer offers to create one. Install `parted` and `dosfstools` alongside the updater dependencies.

To supply the disk explicitly, generate your manifest first with `./ventoy-updater -g`. On Linux, select a whole USB disk with 512-byte logical sectors. Use its stable `/dev/disk/by-id/usb-*` symlink and leave all partitions unmounted. Create an empty mountpoint. Preview the operation and check the printed device, size and serial.

```sh
ls -l /dev/disk/by-id/usb-*
printf 'Verified whole-disk USB symlink: '
read -r USB_BY_ID
sudo mkdir -p /mnt/ventoy-usb
sudo ./ventoy-updater -i -n /mnt/ventoy-usb "$USB_BY_ID"
```

**The next command erases the selected USB.** Back up everything you need first. Type the displayed USB ID at the terminal to confirm. Press Enter to cancel.

```sh
sudo ./ventoy-updater -i /mnt/ventoy-usb "$USB_BY_ID"
```

Before erasure the updater checks tools, minimum scratch space, local source hashes and the Ventoy release package. Locked setup verifies the lock and available reference files and skips conversion requirements. Remote availability and final space needs can still change.

The updater takes an exclusive advisory lock on the whole USB, rechecks its identity and installs GPT Ventoy with Secure Boot support. It then verifies the partitions, mounts exFAT, writes the strict policy and applies the manifest. Record the new `PARTUUID`. See the [Ventoy installation guide](https://www.ventoy.net/en/doc_start.html).

If the disk is busy, close other disk tools and recheck the device before proceeding. If setup stops during partitioning or formatting, inspect the resulting disk layout before any further write. If only an image download failed after installation, retry with `ventoy-updater --update` and the new partition ID. Do not repeat the erase.
