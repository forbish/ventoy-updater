"""Read mounted GPT Ventoy USB identities from macOS diskutil plists."""

import os
import plistlib
import re
import subprocess
import sys
import uuid


def query(*args):
    """Read structured disk metadata without parsing localized text."""
    return plistlib.loads(subprocess.check_output(["/usr/sbin/diskutil", *args]))


def volumes():
    """Yield the mount, GPT ID and volume UUID of each matching data partition."""
    for disk in query("list", "-plist", "external", "physical")["AllDisksAndPartitions"]:
        parts = disk.get("Partitions", [])
        if (disk.get("Content") != "GUID_partition_scheme" or len(parts) != 2
                or parts[1].get("VolumeName") != "VTOYEFI"):
            continue
        device = parts[0]["DeviceIdentifier"]
        if device != disk["DeviceIdentifier"] + "s1":
            continue
        data = query("info", "-plist", device)
        mount = data.get("MountPoint")
        if (not mount or not os.path.isabs(mount) or re.search(r"[\x00-\x1f]", mount)
                or data.get("FilesystemType", "").lower() != "exfat"
                or data.get("BusProtocol") != "USB" or data.get("Internal") is not False
                or data.get("DeviceIdentifier") != device):
            continue
        yield mount, str(uuid.UUID(data["DiskUUID"])), data.get("VolumeUUID", "-")


def main(args):
    """Emit the same records as the Linux discovery and identity checks."""
    if args == ["list"]:
        for mount, partition, _ in volumes():
            print(partition, mount, sep="\t")
    elif len(args) == 2 and args[0] == "info":
        matches = [row for row in volumes() if row[0] == args[1]]
        if len(matches) != 1:
            sys.exit("Expected a mounted exFAT Ventoy USB at " + args[1])
        _, partition, volume = matches[0]
        print("exfat", volume, partition)
    else:
        sys.exit("Expected list or info MOUNTPOINT")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except (OSError, ValueError, KeyError, plistlib.InvalidFileException, subprocess.CalledProcessError) as exc:
        sys.exit(f"Cannot identify Ventoy USB with diskutil: {exc}")
