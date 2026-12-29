![Ventoy Updater](assets/ventoy-updater.svg)

# Ventoy Updater

Keep your Ventoy stick up to date. Pick the images in YAML, preview changes and run one command. The updater verifies each download on the host and checks the copy on the USB.

## Quick start

On Debian or Proxmox VE, mount your [Secure Boot Ventoy stick](docs/recovery.md#secure-boot) and run these commands from a trusted checkout.

```sh
sudo apt install ca-certificates curl jq python3-yaml util-linux
./ventoy-updater -g
sudo ./ventoy-updater --update --dry-run
```

Choose images and review the YAML before saving. Already have `ventoy-manifest.yaml`? Skip `-g`. See the [example](ventoy-manifest.yaml.example) for [custom sources](docs/images.md). Unlisted files stay on the stick.

| To… | Run |
| --- | --- |
| [Install Ventoy on a new USB](docs/provisioning.md#initialize-a-new-stick) **(erases the selected disk)** | `sudo ./ventoy-updater -i` |
| Preview changes | `sudo ./ventoy-updater -u -n` |
| Update images and Ventoy | `sudo ./ventoy-updater -u` |
| [Schedule weekly updates](docs/automation.md) from a root-owned installation | `sudo ./ventoy-updater -d` |

With several sticks attached, [specify the target](docs/commands.md#choose-a-stick). A [portable copy](docs/commands.md#run-from-the-usb) updates its own images without sudo.

## Other hosts

- **Windows** · Use PowerShell 7.3+ and Python with PyYAML. Start with `.\ventoy-updater.ps1 -Generate`. Run `.\ventoy-updater.ps1 -Update -DryRun`, then `.\ventoy-updater.ps1 -Update`. Use `-Deploy` for a weekly task.
- **macOS** · [Experimental image updates](docs/commands.md#macos) use the same POSIX command with GNU utilities.

Bootloader updates require a privileged Linux host. Use `--help` for the short command list.

[Recovery](docs/recovery.md) · [Provisioning](docs/provisioning.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT](LICENSE) · [sh-helpers](sh-helpers.LICENSE)
