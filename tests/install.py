"""Exercise the interactive disk picker without loading any disk writer."""

import os
from pathlib import Path
import pty
import subprocess

updater = Path(__file__).resolve().parents[1] / "ventoy-updater"
source = updater.read_text(encoding="utf-8")
picker = source[source.index("choose_install_target()"):source.index("# Distinguish an empty directory")]
picker = picker.replace("/dev/disk/by-id/usb-*;", "/fake/usb-a /fake/usb-b;")
picker = picker.replace('if [ ! -L "$link" ] || [ ! -b "$link" ]; then continue; fi', ':')
script = """
set -eu
. "$(dirname "$0")/sh-helpers"
uid=0
lsblk() { echo disk; }
""" + picker + """
choose_install_target
test "$install_disk" = /fake/usb-b
test "$install_root" = /mnt/ventoy-usb
confirm_install "$install_disk"
"""

for reply, expected in (("2\n\nusb-b\n", True), ("2\n\nusb-a\n", False),
                        ("2\n\n\n", False), ("\n", False)):
    master, slave = pty.openpty()
    try:
        os.write(master, reply.encode())
        result = subprocess.run(["dash", "-c", script, str(updater)], stdin=slave,
                                capture_output=True, timeout=5)
        assert (result.returncode == 0) == expected, (reply, result.stderr)
    finally:
        os.close(master)
        os.close(slave)

print("USB selection and confirmation fixtures passed.")
