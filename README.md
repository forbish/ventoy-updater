![Ventoy Updater](assets/ventoy-updater.svg)

# Ventoy Updater

Keep your Ventoy stick up to date. Pick the images in YAML, preview changes and run one command. The updater verifies each download on the host and checks the copy on the USB.

## Quick start

On Debian or Proxmox VE, mount your [Secure Boot Ventoy stick](docs/recovery.md#secure-boot) and run these commands from a trusted checkout.

```sh
sudo apt install ca-certificates curl jq python3-yaml util-linux
test -e ventoy-manifest.yaml || cp ventoy-manifest.yaml.example ventoy-manifest.yaml
sudo ./ventoy-updater --update --dry-run
```

The [example](ventoy-manifest.yaml.example) keeps a Proxmox VE installer and a Debian cloud image. Edit `ventoy-manifest.yaml` to [choose other images](docs/images.md). Unlisted files stay on the stick.

| To… | Run |
| --- | --- |
| Preview changes | `sudo ./ventoy-updater -u -n` |
| Update images and Ventoy | `sudo ./ventoy-updater -u` |
| [Schedule weekly updates](docs/automation.md) from a root-owned installation | `sudo ./ventoy-updater -i` |

With several sticks attached, [specify the target](docs/commands.md#choose-a-stick). A [portable copy](docs/commands.md#run-from-the-usb) updates its own images without sudo.

## Other hosts

- **Windows** · Use PowerShell 7.3+ and Python with PyYAML. Run `.\ventoy-updater.ps1 -Update -DryRun`, then `.\ventoy-updater.ps1 -Update`. Use `-Install` for a weekly task.
- **macOS** · [Experimental image updates](docs/commands.md#macos) use the same POSIX command with GNU utilities.

Bootloader updates require a privileged Linux host. Use `--help` for the short command list.

[Recovery](docs/recovery.md) · [Provisioning](docs/provisioning.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT](LICENSE) · [sh-helpers](sh-helpers.LICENSE)
