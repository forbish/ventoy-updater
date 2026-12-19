"""Validate and normalize the host manifest for both updater commands."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

try:
    import yaml
except ImportError:
    sys.exit("Manifest parsing requires PyYAML (python3-yaml on Debian/PVE).")


PRESETS = r"""
proxmox-ve:
  provider: sums
  base: https://download.proxmox.com/iso
  selector: '^proxmox-ve_[0-9]+\.[0-9]+-[0-9]+\.iso$'
  file: Proxmox VE.iso
debian-13-cloud:
  provider: sums
  base: https://cloud.debian.org/images/cloud/trixie/latest
  sha: 512
  selector: '^debian-13-generic-amd64\.qcow2$'
  file: debian-13-generic-amd64.qcow2
alpine-3-25-cloud:
  provider: sidecar
  base: https://cdn.alpinelinux.org/alpine/v3.25/releases/cloud
  sha: 512
  selector: '^alpine-3\.25\.[0-9]+-x86_64-cloudinit-r[0-9]+\.qcow2$'
  file: alpine-3.25-x86_64-cloudinit.qcow2
talos-amd64:
  provider: github
  base: https://github.com/siderolabs/talos/releases/download
  index: https://api.github.com/repos/siderolabs/talos/releases/latest
  selector: metal-amd64.raw.zst
  transform: qcow2
  file: Talos Linux amd64 (official).qcow2
windows-11-amd64:
  provider: windows11
  base: https://www.microsoft.com/en-us/software-download/windows11
  esd-index: https://fe3.delivery.mp.microsoft.com/UpdateMetadataService/updates/search/v1/bydeviceinfo/
  selector: English 64-bit
  file: Windows 11 x64 (en-US).iso
windows-server-2025-eval:
  provider: server-eval
  base: https://go.microsoft.com/fwlink/?linkid=2345730
  index: https://www.microsoft.com/en-us/evalcenter/download-windows-server-2025
  file: Windows Server 2025 Evaluation x64 (en-US).iso
"""


class ManifestLoader(yaml.SafeLoader):
    def construct_mapping(self, node, deep=False):
        mapping = {}
        for key_node, value_node in node.value:
            key = self.construct_object(key_node, deep=deep)
            if not isinstance(key, str) or key in mapping:
                raise ValueError(f"Invalid or duplicate YAML key: {key!r}")
            mapping[key] = self.construct_object(value_node, deep=deep)
        return mapping


def mapping(value, keys, label):
    if not isinstance(value, dict):
        raise ValueError(f"{label} must be a mapping")
    unknown = set(value) - keys if keys is not None else set()
    if unknown:
        raise ValueError(f"{label} has unknown keys: {sorted(unknown)}")
    return value


def validate_fields(name, item, preset):
    provider = (preset or item).get("provider")
    allowed = {"file", "legacy"}
    required = set()
    if preset:
        if provider == "windows11":
            allowed.add("download")
        elif provider == "server-eval":
            required.update({"selector", "approved-sha256"})
    else:
        required.update({"provider", "file"})
        if provider in ("local", "pinned"):
            required.update({"approved-sha256", "path" if provider == "local" else "url"})
        elif provider in ("sums", "sidecar", "github"):
            required.update({"base", "selector"})
            allowed.update({"index", "transform"})
            if provider == "github":
                required.add("index")
            else:
                allowed.add("sha")
        else:
            raise ValueError(f"sources.{name}: unknown provider {provider!r}")
    mapping(item, allowed | required, f"sources.{name}")
    missing = required - item.keys()
    if missing:
        raise ValueError(f"sources.{name}: missing {sorted(missing)}")


def validate_row(name, row, preset):
    def require(condition, message):
        if not condition:
            raise ValueError(f"sources.{name}: {message}")

    def matches(value, pattern):
        return isinstance(value, str) and re.fullmatch(pattern, value, re.ASCII)

    leaf = r"(?i)(?=.{1,255}\Z)[a-z0-9][a-z0-9 ._()+&\x27-]*\.(iso|img|qcow2)"
    def valid_filename(value):
        # Windows reserves device names even before additional suffixes.
        return matches(value, leaf) and not re.fullmatch(
            r"CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9]",
            value.partition(".")[0].rstrip(), re.IGNORECASE | re.ASCII)

    file = row["file"]
    require(valid_filename(file), "invalid file")
    if preset:
        require(Path(file).suffix.lower() == Path(preset["file"]).suffix.lower(),
                "file extension must match the preset")
    sha = row["sha"]
    require(type(sha) is int and sha in (256, 512), "sha must be 256 or 512")
    if "approved-sha256" in row:
        require(matches(row["approved-sha256"], r"[0-9a-f]{64}"), "invalid approved-sha256")
    require(matches(row.get("selector"), r"[^\x00-\x1f\x7f]+"), "invalid selector or path")
    if row["provider"] in ("sums", "sidecar"):
        if os.name == "nt":
            try:
                re.compile(row["selector"])
            except re.error as err:
                raise ValueError(f"invalid selector: {err}") from err
        else:
            probe = subprocess.run(["awk", """BEGIN { matched = "" ~ ENVIRON["VENTOY_PATTERN"] }"""],
                                   env={**os.environ, "VENTOY_PATTERN": row["selector"]},
                                   stderr=subprocess.PIPE)
            require(probe.returncode == 0, "invalid awk selector")
    if row["provider"] in ("github", "server-eval"):
        require(matches(row["selector"], r"[A-Za-z0-9][A-Za-z0-9._+-]*"), "expected exact asset name")
    if row["provider"] != "local":
        for key in ("base", "index", "esd-index"):
            if key != "esd-index" or key in row:
                require(matches(row.get(key), r"https://[A-Za-z0-9][A-Za-z0-9./?=%_&+-]+"),
                        f"invalid HTTPS {key}")
    require(row["transform"] == "none" or
            (row["transform"] == "qcow2" and row["folder"] == "disk"), "invalid transform")
    if "legacy" in row:
        legacy = mapping(row["legacy"], {"file", "sha"}, f"sources.{name}.legacy")
        require(valid_filename(legacy.get("file")), "invalid legacy file")
        require(matches(legacy.get("sha"), rf"[0-9a-f]{{{sha // 4}}}"), "invalid legacy sha")


def normalize(data):
    """Validate a file or a wizard preview through the same parser."""
    if len(data) > 1_048_576:
        raise ValueError("manifest exceeds 1 MiB")
    config = mapping(yaml.load(data, Loader=ManifestLoader), {"version", "sources"}, "manifest")
    if type(config.get("version")) is not int or config["version"] != 2:
        raise ValueError("manifest requires version: 2 and a sources mapping")
    presets = yaml.load(PRESETS, Loader=ManifestLoader)
    rows = []
    owners = {}
    for position, (name, source) in enumerate(mapping(config.get("sources"), None, "sources").items()):
        if not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", name):
            raise ValueError(f"Invalid source name: {name!r}")
        item = mapping(source, None, f"sources.{name}")
        validate_fields(name, item, presets.get(name))
        row = {"sha": 256, "transform": "none", **presets.get(name, {}), **item}
        if row.get("provider") == "windows11":
            download = row.get("download", "esd")
            if download not in ("esd", "iso"):
                raise ValueError(f"sources.{name}.download must be esd or iso")
            if "VENTOY_WINDOWS11_ESD" in os.environ:
                if os.environ["VENTOY_WINDOWS11_ESD"] not in ("0", "1"):
                    raise ValueError("VENTOY_WINDOWS11_ESD must be 0 or 1")
                download = "esd" if os.environ["VENTOY_WINDOWS11_ESD"] == "1" else "iso"
            row["download"] = download
        elif "download" in row:
            raise ValueError(f"sources.{name}.download applies only to Windows 11")
        provider = row.get("provider")
        if provider in ("local", "pinned"):
            row["base"] = row.get("url") if provider == "pinned" else "-"
            row["selector"] = row["path"] if provider == "local" else "pinned"
            if provider == "local" and (not isinstance(row["selector"], str)
                                       or not row["selector"] or row["selector"] == "-"):
                raise ValueError(f"{name} requires a local path")
        if "index" not in row and isinstance(row.get("base"), str):
            base = row["base"]
            algorithm = row["sha"]
            suffix = f"/SHA{algorithm}SUMS" if provider == "sums" else "/" if provider == "sidecar" else ""
            row["index"] = base.rstrip("/") + suffix if suffix else base
        if provider in ("sums", "sidecar", "github") and isinstance(row.get("base"), str):
            row["base"] = row["base"].rstrip("/")
        file = row.get("file")
        if not isinstance(file, str):
            raise ValueError(f"{name} requires a destination file")
        row["folder"] = "disk" if file.lower().endswith(".qcow2") else "iso"
        validate_row(name, row, presets.get(name))
        legacy = row.get("legacy")
        legacy_name = legacy["file"] if legacy else None
        for filename in (file, legacy_name):
            if filename is None:
                continue
            key = filename.casefold()
            if key in owners and owners[key] != position:
                raise ValueError(f"Duplicate or conflicting image name: {filename}")
            owners[key] = position
        for yaml_key, json_key in (("esd-index", "esd_index"), ("approved-sha256", "approved_sha256")):
            if yaml_key in row:
                row[json_key] = row.pop(yaml_key)
        rows.append(row)
    if not rows:
        raise ValueError("sources must contain at least one image")
    result = {"images": rows}
    if sys.argv[2:] == ["--fingerprint"]:
        # Match the original jq -cS output byte for byte, including the final LF.
        canonical = json.dumps(result, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
        result["manifest-sha256"] = hashlib.sha256((canonical + "\n").encode()).hexdigest()
    return result


def generate(manifest):
    """Offer starter sources offline. Publish only a validated, accepted selection."""
    if manifest.exists() or manifest.is_symlink():
        raise ValueError("Already exists. Edit sources in your manifest or move it aside first.")
    presets = yaml.load(PRESETS, Loader=ManifestLoader)
    notes = {"talos-amd64": "Linux conversion", "windows-11-amd64": "Linux ESD conversion",
             "windows-server-2025-eval": "requires publisher filename and SHA-256"}
    choices = {}
    print("Choose starter images. You can edit sources in YAML later.")
    for number, (name, row) in enumerate(presets.items(), 1):
        choices[str(number)] = name
        note = f" ({notes[name]})" if name in notes else ""
        print(f"  {number}. {row['file']}{note}")
    print("  +  Add a local file or fixed HTTPS download with a known SHA-256")
    tokens = input("Numbers separated by spaces, e.g. 1 2 + (Enter cancels): ").replace(",", " ").split()
    if not tokens:
        sys.exit("Cancelled.")
    sources = {}
    for token in tokens:
        if token == "+":
            name = input("Source name (e.g. rescue-iso): ").strip()
            if name in presets:
                raise ValueError("Choose a name distinct from the built-in presets.")
            location = input("Local path or HTTPS URL: ").strip()
            if "://" in location and not location.startswith("https://"):
                raise ValueError("Use HTTPS for remote images.")
            item = ({"provider": "pinned", "url": location} if location.startswith("https://")
                    else {"provider": "local", "path": location})
            item["file"] = input("Filename on USB: ").strip()
            item["approved-sha256"] = input("Approved SHA-256: ").strip().lower()
        elif token in choices:
            name = choices[token]
            item = {}
            if name == "windows-server-2025-eval":
                item["selector"] = input("Exact Microsoft ISO filename: ").strip()
                item["approved-sha256"] = input("Approved SHA-256: ").strip().lower()
        else:
            raise ValueError(f"Unknown selection: {token!r}")
        if name in sources:
            raise ValueError(f"Duplicate selection: {name}")
        sources[name] = item
    data = yaml.safe_dump({"version": 2, "sources": sources}, sort_keys=False)
    normalize(data)
    print(f"\n{manifest}\n{data}")
    if input("Save this manifest? [y/N] ").strip().lower() not in ("y", "yes"):
        sys.exit("Cancelled.")
    with open(manifest, "x", encoding="utf-8", opener=lambda path, flags: os.open(path, flags, 0o600)) as stream:
        stream.write(data)
    print("Saved. Use update with dry-run to check your stick.")


try:
    manifest = Path(sys.argv[1])
    if sys.argv[2:] == ["--generate"]:
        generate(manifest)
    else:
        with manifest.open(encoding="utf-8") as stream:
            print(json.dumps(normalize(stream.read(1_048_577))))
except (EOFError, KeyboardInterrupt):
    sys.exit("Cancelled.")
except (OSError, ValueError, yaml.YAMLError) as err:
    sys.exit(f"{sys.argv[1]}: {err}")
