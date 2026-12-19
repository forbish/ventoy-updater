"""Test macOS partition selection without invoking diskutil or touching media."""

from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from runpy import run_path
from unittest.mock import patch
import plistlib

adapter = run_path(str(Path(__file__).resolve().parents[1] / "ventoy-macos.py"))
partition = "4bf16618-34bb-43d0-bb89-7d021e938c63"
mount = "/Volumes/My Ventoy"
info = dict(DeviceIdentifier="disk8s1", DiskUUID=partition.upper(), BusProtocol="USB",
            Internal=False, FilesystemType="exfat", MountPoint=mount)
disk = dict(DeviceIdentifier="disk8", Content="GUID_partition_scheme",
            Partitions=[dict(DeviceIdentifier="disk8s1"), dict(VolumeName="VTOYEFI")])


def query(command):
    """Stand in for structured diskutil responses on a USB and internal disk."""
    assert command[0] == "/usr/sbin/diskutil"
    if command[1] == "list":
        return plistlib.dumps(dict(AllDisksAndPartitions=[disk]))
    assert command[1:] == ["info", "-plist", "disk8s1"]
    return plistlib.dumps(info)


with patch("subprocess.check_output", query), redirect_stdout(StringIO()) as output:
    adapter["main"](["list"])
    adapter["main"](["info", mount])
    assert output.getvalue() == f"{partition}\t{mount}\nexfat - {partition}\n"
    info["Internal"] = True
    assert not list(adapter["volumes"]())
    info["Internal"] = False
    disk["Partitions"][1]["VolumeName"] = "other"
    assert not list(adapter["volumes"]())
print("macOS diskutil fixtures passed.")
