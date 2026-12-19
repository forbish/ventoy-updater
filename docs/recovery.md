# Troubleshooting

[Back to the quick start](../README.md)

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

## Space and recovery

Updates verify the staged file and the copy on the USB before publishing it. If the drive cannot hold both versions, the updater verifies a host backup before reclaiming the old file. Leave room on the host for the largest source, conversion work, any rollback and headroom. Allow 512 MiB of USB headroom. Linux reserves another 14 GiB for QCOW2 or 24 GiB for ESD conversion.

**Linux.** Scratch defaults to `/tmp` and root state to `/var/lib/ventoy-refresh/<PARTUUID>`. Set `TMPDIR` or `VENTOY_REFRESH_STATE_DIR` to use different host paths. Keep per-partition state private to the updater account. Retry `--update` to process pending image recovery before publisher discovery. Preserve the evidence if the original disk, content or backup cannot be verified. Inspect unrecognized `.part` files before moving them aside.

If `/tmp` is a small RAM filesystem, set `TMPDIR` to a disk-backed host directory with enough room for the download and conversion.

**Retry limits on Linux and Windows.** A growing interrupted download gets up to three range resumes in one run. A stalled transfer stops. A completed file with the wrong digest or size, a failed USB copy or a USB digest mismatch gets one fresh staging attempt after cleanup and successful recovery. Each fresh attempt uses the original approved digest. Failed safety checks and pending recovery block replacement.

If an image transaction ultimately fails, check `ventoy-updater.log` at the root of the data partition. It records a UTC timestamp, filename, attempt count and reason without signed URLs. The log is best effort. Check host stderr or the cron journal for discovery errors, failed identity checks, unavailable media and detailed diagnostics. A USB log is writable by anyone with access to the stick.

**Linux resume across runs.** By default, failed downloads are discarded. Set `VENTOY_REFRESH_RESUME=1` to retain owned, interrupted downloads in state. Retry with the same setting, source and checksum. Only missing bytes are charged against the state filesystem, plus conversion space if it also holds scratch.

**Windows.** Keep scratch and `%LOCALAPPDATA%\ventoy-updater\state\<partition GUID>` on the host. Reconnect the same stick and run `-Update` as the original user. Recovery validates the partition GUID, disk `UniqueId` and policy before selecting a layout or contacting publishers. The drive letter and disk number may change. `-DryRun` reports pending recovery. If identity is uncertain, the destination changed or the backup fails verification, preserve `pending.json` and its rollback files for inspection.
