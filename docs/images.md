# Choosing images

[Back to the quick start](../README.md)

## Choose images

Run `./ventoy-updater -g` or `.\ventoy-updater.ps1 -Generate` without a drive attached. Enter `1 2` for Proxmox VE and Debian cloud, or add `+` for a local file or fixed HTTPS URL with an approved SHA-256. The list comes from the built-in presets. It does not query publishers or guarantee boot compatibility.

Check the YAML and answer `y` to save it beside the updater. Existing manifests stay intact. To add another distribution later, edit `sources` using the [examples](../ventoy-manifest.yaml.example) below.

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

GitHub releases must use stable `vX.Y.Z` tags and publish asset SHA-256 digests. Use `transform: qcow2` only for zstd-compressed raw disks with a QCOW2 destination. The [example manifest](../ventoy-manifest.yaml.example) includes more providers.

## Windows and VM images

- **Talos and custom QCOW2 conversions** require `zstd` and `qemu-img` (`qemu-utils` on Debian). The Linux converter limits raw expansion to 6 GiB and verifies the converted disk against the raw bytes.
- **Windows 11 ESD** is the default. Install `libarchive-tools`, `openssl`, `wimtools` and `xorriso` on Debian. The updater verifies Microsoft’s catalog before selecting an en-US AMD64 consumer ESD. It tries HTTPS first. Only approved Microsoft delivery URLs can fall back to HTTP, with the expected size and SHA-256 obtained independently. The converter checks the AMD64 setup and installation indexes. The resulting ISO has its own digest.
- **Windows 11 direct ISO** uses `windows-11-amd64: {download: iso}`. Supply a local file via `VENTOY_WINDOWS11_ISO` or, on Linux, a fresh Microsoft URL via `VENTOY_WINDOWS11_URL`. The updater compares the ISO with the published English x64 hash. Clear those variables before returning to ESD mode. The optional `VENTOY_WINDOWS11_ESD` override (`1` or `0`) changes the resolved manifest, including the lock fingerprint.
- **Windows Server 2025 Eval** requires an exact release filename and a reviewed SHA-256. If Microsoft changes the redirect, review both before updating the manifest. See [Windows 11 downloads](https://www.microsoft.com/en-us/software-download/windows11) and [Server 2025 Evaluation](https://www.microsoft.com/en-us/evalcenter/download-windows-server-2025).

Use a license matching the edition you install. See [Microsoft’s activation guidance](https://support.microsoft.com/en-us/windows/activation/activate-windows).
