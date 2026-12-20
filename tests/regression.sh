#!/bin/sh
# Offline CLI tests. Only discovery, download transport and volume identity are simulated.
set -eu
cd "$(dirname "$0")/.."
lab=$(mktemp -d /var/tmp/ventoy-test.XXXXXXXX)
trap 'rm -rf -- "$lab"' EXIT
media=$(mktemp -d /dev/shm/ventoy-test.XXXXXXXX)
trap 'rm -rf -- "$lab" "$media"' EXIT
cp sh-helpers ventoy-manifest.py ventoy-updater ventoy-manifest.yaml.example "$lab"
cd "$lab"
mkdir bin "$media/ventoy" scratch
# Capture the host tools before installing test doubles (/bin on Alpine).
real_df=$(command -v df)
real_cat=$(command -v cat)
export real_df real_cat
export PATH="$lab/bin:$PATH" TMPDIR="$lab/scratch" VENTOY_REFRESH_STATE_DIR="$lab/state"
id="$(cat /proc/sys/kernel/random/uuid)"
export id lab media
trap 'rm -f -- "/run/lock/ventoy-refresh-$id.lock"; rm -rf -- "$lab" "$media"' EXIT
unset VENTOY_WINDOWS11_ESD VENTOY_WINDOWS11_URL VENTOY_WINDOWS11_ISO VENTOY_LOCK_SOURCE VENTOY_REFRESH_RESUME
manifest=ventoy-manifest.yaml
run() { cli "$media" "$id" "$@"; }
reject() {
    if "$@" >failure.log 2>&1; then echo "Unexpected success: $*" >&2; exit 1; fi
}
fixture_hash() { value=$(sha256sum <"$1") || return 1; printf '%s\n' "${value%% *}"; }
cat >bin/findmnt <<'EOF'
#!/bin/sh
if [ -f "$lab/race" ]; then
    for marker in "$lab/state/$id/"*.publish; do
        if [ -f "$marker" ]; then
            echo concurrent >"$media/test.iso.part"
            rm "$lab/race"
            break
        fi
    done
fi
echo "exfat ABCD-1234 $id"
EOF
chmod +x bin/findmnt
echo '{"control":[{"VTOY_SECURE_BOOT_POLICY":"1"}]}' >"$media/ventoy/ventoy.json"
cp "$manifest.example" "$manifest"
# Validate the sourced helper, diagnostics and both CLI layouts before writes.
# Resolve the runner before the missing-dependency fixture restricts PATH.
case ${TEST_SHELL:-} in
    busybox-ash) runner=$(command -v busybox) ;;
    bash-posix) runner=$(command -v bash) ;;
    zsh-sh) runner=$(command -v zsh) ;;
    '') runner='' ;;
    *) runner=$(command -v "$TEST_SHELL") ;;
esac
# Pass mode flags as separate arguments. Never evaluate a shell command string.
run_script() {
    case ${TEST_SHELL:-} in
        busybox-ash) set -- ash "$@" ;;
        bash-posix) set -- --posix "$@" ;;
        zsh-sh) set -- --emulate sh -f "$@" ;;
        zsh) set -- -f "$@" ;;
        '') "$@"; return ;;
    esac
    "$runner" "$@"
}
cli() { run_script "$lab/ventoy-updater" "$@"; }

# Exercise the raw writer's coordination without a block device or root.
# Replace just the entry point in a temporary copy, keeping the real helpers.
mkdir coordination
touch coordination/disk
cat >bin/udevadm <<'EOF'
#!/bin/sh
echo "$*"
EOF
sed '/^main /,$d' ventoy-updater >probe
cat >>probe <<'EOF'
if confirm_install /dev/disk/by-id/usb-fixture </dev/null; then exit 1; fi
(
    lock_disk coordination/disk
    if flock -s -n coordination/disk true; then exit 1; fi
    bound_udev_wait coordination
    [ "$(udevadm settle)" = 'settle --timeout=0' ]
    [ "$(udevadm settle --timeout=3)" = 'settle --timeout=3' ]
    [ "$(udevadm trigger --action=change)" = 'trigger --action=change' ]
)
flock -s -n coordination/disk true
[ "$(udevadm settle)" = 'settle' ]
if (
    flock() { return 1; }
    lock_disk coordination/disk
    touch coordination/wrote
) 2>coordination/error; then exit 1; fi
grep -q 'Could not lock' coordination/error
test ! -e coordination/wrote
EOF
chmod +x bin/udevadm probe
run_script "$lab/probe"
rm bin/udevadm

invalid() {
    status=0
    cli "$@" >failure.log 2>&1 || status=$?
    if [ "$status" != 2 ]; then cat failure.log >&2; echo "Expected usage error for $*" >&2; exit 1; fi
}
(cd / && cli -h) >help.txt
# Keep first-use help short. Advanced operations stay in the reference.
test "$(wc -l <help.txt)" -le 42
for action in generate deploy update install dry-run verbose debug version help; do
    grep -qw -- "--$action" help.txt
done
if grep -Eq -- '--(apply|validate|init|erase|doctor|locked|check|with-bootloader)' help.txt; then exit 1; fi
grep -q '████' help.txt
grep -q 'Examples:' help.txt
rm "$manifest"
printf '1 2\nn\n' | reject cli -g
test ! -e "$manifest"
printf '99\n' | reject cli --generate
printf '+\nrescue\nhttp://example.org/bad.iso\n' | reject cli --generate
grep -q 'Use HTTPS' failure.log
printf '6 +\nserver.iso\n%064d\nutility\nhttps://example.org/test.iso\nTest.iso\n%064d\ny\n' 1 2 | cli --generate
cli --validate
rm "$manifest"
test ! -e "$manifest"
printf '1,2 3 4 5\ny\n' | cli -g
cli --validate
cp "$manifest" generated
reject cli --generate
cmp "$manifest" generated
rm "$manifest"
printf '+\nrescue\n/srv/test.iso\nTest.iso\n%064d\ny\n' 0 | cli --generate
cli --validate
cp "$manifest.example" "$manifest"
invalid -g -u
invalid -g -d
invalid -i -d
reject cli -i -n "$lab" "$id"
grep -q 'whole-disk' failure.log
invalid --init "$media" "$id"
invalid --update --erase "$media" "$id"
invalid -u -i
invalid -n -d
invalid --update -u
invalid --dry-run --apply
invalid -u --locked
cli >result.log
cmp help.txt - <result.log
cli --help >result.log
cmp help.txt - <result.log
cli --version >result.log
grep -E '^forbish/ventoy-updater v[0-9]+\.[0-9]+\.[0-9]+' <result.log
[ "$(cli -v)" = "$(cli --version)" ]
mv sh-helpers hidden
reject cli --help
grep -q 'readable sh-helpers' failure.log
mv hidden sh-helpers
invalid --check
invalid --unknown
invalid --check "$media" "$id
trailing"
invalid -a --check "$media" "$id"
invalid --apply --erase "$media" "$id"
invalid --init --erase --erase "$media" /dev/disk/by-id/usb-test
invalid --check --with-bootloader "$media" "$id"
invalid --install-cron --locked "$media" "$id"
invalid --init --with-bootloader "$media" /dev/disk/by-id/usb-test
invalid "$media" "$id" --apply --locked -l
invalid "$media" "$id" --apply -a
invalid --validate "$media" "$id"
invalid --doctor "$media"
invalid --check "$media" invalid
invalid --check "$media" "$id" --apply
invalid --update-ventoy "$media" ABCD-1234
invalid --apply "$media" ABCD-1234
invalid --apply --locked "$media" ABCD-1234
cli -D --validate >validation.out 2>diagnostics.log
grep -q '^DEBUG ' diagnostics.log
grep -q '^INFO ' diagnostics.log
grep -q '^SUCCESS ' diagnostics.log
grep -q '^Valid manifest' validation.out
cli --validate
for sources in '{}' '{proxmox-ve: {}, proxmox-ve: {}}' \
    "{proxmox-ve: {file: $(printf '%0252d' 0).iso}}" \
    '{proxmox-ve: {file: con.iso}}' '{proxmox-ve: {file: Lpt2.backup.iso}}' \
    '{proxmox-ve: {approved-sha256: bad}}' '{debian-13-cloud: {file: Example.iso}}' \
    '{custom: {provider: pinned, url: "http://example.org/a", file: a.iso}}' \
    '{bad: {provider: sums, base: "https://example.org", selector: "[", file: a.iso}}' \
    '{windows-server-2025-eval: {}}' '{talos-amd64: {download: iso}}' \
    '{proxmox-ve: {file: A.iso}, windows-11-amd64: {file: a.iso}}' \
    "{custom: {provider: local, file: a.iso, approved-sha256: '$(fixture_hash "$manifest.example")'}}"; do
    printf 'version: 2\nsources: %s\n' "$sources" >"$manifest"
    reject cli --validate
done
cat >"$manifest" <<EOF
version: 2
sources:
  windows-server-2025-eval: {selector: server.iso, approved-sha256: "$(fixture_hash "$manifest.example")"}
  windows-11-amd64: {download: iso}
  alpine-3-25-cloud: {}
  utility: {provider: pinned, url: "https://example.org/a.iso", file: Utility.iso, approved-sha256: "$(fixture_hash "$manifest.example")"}
  mirror: {provider: sidecar, base: "https://example.org", selector: "^image[.]iso$", file: Mirror.iso}
  release: {provider: sums, sha: 512, base: "https://example.org", selector: "^tool[.]iso$", file: Tool.iso}
EOF
cli --validate
echo abc >image
local_manifest() {
    printf "version: 2\nsources:\n  test: {provider: local, path: image, file: test.iso, approved-sha256: '%s'}\n" "$(fixture_hash image)" >"$manifest"
}
local_manifest
# Discovery ignores internal disks and refuses ambiguity before writing.
cat >bin/lsblk <<'EOF'
#!/bin/sh
cat "$lab/inventory"
EOF
chmod +x bin/lsblk
inventory() {
    jq -n --arg path "$media" --arg id "$id" --argjson count "$1" '
        def disk($bus; $path): {type:"disk",tran:$bus,pttype:"gpt",children:[
            {type:"part",fstype:"exfat",mountpoint:$path,partuuid:$id},
            {type:"part",fstype:"vfat",label:"VTOYEFI"}]};
        {blockdevices: ([disk("sata"; "/")] + [range($count) | disk("usb"; if .==0 then $path else "/tmp" end)])}
    ' > inventory
}
inventory 0
reject cli -u
grep -q 'No mounted' failure.log
inventory 2
reject cli --update
grep -q 'Several Ventoy' failure.log
inventory 1
# Exercise privileged routing without permitting disk or scheduler operations.
# Expand mode and uid inside the test shell only.
# shellcheck disable=SC2016
sed -e '/^main /,$d' -e '/^    parse_cli /a\
    if [ "$mode" = --apply ]; then uid=$(id -u); fi' ventoy-updater >route
cat >>route <<'EOF'
uid=0
# Host-only utilities are intentionally unavailable inside some CI containers.
lsblk() { "$lab/bin/lsblk"; }
blockdev() { exit 1; }
blkid() { exit 1; }
update_ventoy() { echo "$1" >>"$lab/routes"; }
install_cron() {
    test "$routine" = true
    test "$bootloader" = --with-bootloader
    echo install >>"$lab/routes"
}
main "$@"
EOF
chmod +x route
mock_usb_space() {
    export usb_free="$1"
cat >bin/df <<'EOF'
#!/bin/sh
for last do :; done
if [ "$last" = "$media" ]; then
    printf 'Filesystem blocks used available\nusb 1 0 %s\n' "$usb_free"
else
    exec "$real_df" "$@"
fi
EOF
    chmod +x bin/df
}
# Start one byte below the USB reserve. A four-byte replacement needs
# at least five reclaimable bytes. Never discard an undersized original.
mock_usb_space 536870911
printf old! >"$media/test.iso"
run_script "$lab/route" -u -n
run_script "$lab/route" -d
test "$(cat "$media/test.iso")" = old!
reject run_script "$lab/route" -u
grep -q 'Insufficient USB space' failure.log
test "$(cat "$media/test.iso")" = old!
rm "$media/ventoy-updater.log"
printf older >"$media/test.iso"
run_script "$lab/route" --update
cmp image "$media/test.iso"
printf '%s\n' --check-ventoy install --update-ventoy | cmp - routes
rm "$media/test.iso" route routes bin/df
if [ "$(id -u)" != 0 ]; then
    cli --update --dry-run
    cli -n
    test ! -e "$media/test.iso"
    cli -u
    cmp image "$media/test.iso"
    rm "$media/test.iso"
    reject cli -d
    grep -q 'trusted host' failure.log
fi
inventory 2
# Reproduce a portable install on noexec media. Use the same trusted
# fixture bytes for a manual run. Scheduling and locks must stay off USB.
mkdir "$media/portable"
cp ventoy-updater ventoy-manifest.py sh-helpers "$manifest" image "$media/portable/"
portable() { sh "$media/portable/ventoy-updater" "$media" "$id" "$@"; }
if [ "$(id -u)" != 0 ]; then
    portable --doctor
    sh "$media/portable/ventoy-updater" --update
    cmp image "$media/test.iso"
    rm "$media/test.iso"
else
    reject portable --apply
fi
reject portable --install-cron
reject portable --write-lock
reject portable --apply --with-bootloader
reject portable --check --locked
rm -rf "$media/portable"
rm bin/lsblk inventory
cli --check "$media" ABCD-1234
# Matching artifact bytes alone never authorize moving a legacy file.
cp image "$media/old.iso"
printf "version: 2\nsources:\n  sample: {provider: local, path: image, file: test.iso, approved-sha256: '%s', legacy: {file: old.iso, sha: '%064d'}}\n" "$(fixture_hash image)" 0 >"$manifest"
run --apply
cmp image "$media/old.iso"
cmp image "$media/test.iso"
rm "$media/test.iso"
sed -i "s/$(printf '%064d' 0)/$(fixture_hash image)/" "$manifest"
run --apply
test ! -e "$media/old.iso"
cmp image "$media/test.iso"
rm "$media/test.iso"
local_manifest
reject cli "$media" 00000000-0000-0000-0000-000000000000 --apply
want_apply=true erase=true locked=true cli "$media" "$id" >result.log
grep 'Available:' <result.log
test ! -e "$media/test.iso"
cli -a -V "$media" "$id" 2>progress.log
grep -q 'Publishing verified image' progress.log
run --write-lock
python3 ventoy-manifest.py "$manifest" --fingerprint >parsed.json
jq -cS 'del(."manifest-sha256")' parsed.json >canonical.json
test "$(fixture_hash canonical.json)" = "$(jq -r '."manifest-sha256"' ventoy-manifest.lock.json)"
cli -c -l "$media" "$id" >result.log
grep 'Current:' <result.log
cli --apply --locked "$media" "$id" >result.log
grep 'Current:' <result.log
run --check --locked >result.log
grep 'Current:' <result.log
echo changed >image
# Already-current targets need no local source. Force a replacement for the mismatch test.
echo previous >"$media/test.iso"
reject run --apply --locked
grep -qx previous "$media/test.iso"
test -z "$(ls -A scratch)"
local_manifest
reject run --check --locked
# Force the backup path and interrupt publication after reclaiming USB space.
mock_usb_space 536870912
cat >bin/cat <<'EOF'
#!/bin/sh
case ${2:-} in
    */source.part)
        if [ -e "$lab/corrupt-once" ]; then
            rm "$lab/corrupt-once"
            echo corrupt
            exit 0
        fi
        [ -e "$lab/recover" ] || exit 1 ;;
esac
exec "$real_cat" "$@"
EOF
chmod +x bin/df bin/cat
# Another writer creates the predictable name after reservation. Force a
# failed copy with ample space so cleanup can touch only our random partial.
mv bin/df bin/df-hidden
touch race
reject run --apply
grep -qx concurrent "$media/test.iso.part"
test -z "$(find "$media" -name 'ventoy-*.part' -print -quit)"
rm "$media/test.iso.part"
mv bin/df-hidden bin/df
reject run --apply
grep -q 'Restored previous image' failure.log
grep -qx previous "$media/test.iso"
test ! -e "$media/test.iso.part"
grep -q 'attempts=2 status=74' "$media/ventoy-updater.log"
rm "$media/ventoy-updater.log"
touch corrupt-once recover
run --apply 2>retry.log
grep -q 'USB checksum mismatch' retry.log
test ! -e "$media/ventoy-updater.log"
rm bin/cat recover
rm bin/df
cmp image "$media/test.iso"
cli --doctor
run --doctor
VENTOY_REFRESH_STATE_DIR=$media/state reject run --apply
test ! -e "$media/state"
mkdir "state/$id/boot-recovery"
reject run --doctor
rmdir "state/$id/boot-recovery"
# A rollback owner does not authorize deleting someone else's partial.
key=$(printf 'test.iso\n' | sha256sum)
backup=state/$id/${key%% *}.rollback
mv "$media/test.iso" "$backup"
printf '%s\t256\t%s\t%s\n' "$media/test.iso" "$(fixture_hash "$backup")" "$(fixture_hash "$manifest")" >"$backup.owner"
echo unrelated >"$media/test.iso.part"
reject run --apply
grep -qx unrelated "$media/test.iso.part"
cmp image "$backup"
test -f "$backup.owner"
printf '%s\n' "$media/test.iso" >"$backup.publish"
reject run --apply
grep -qx unrelated "$media/test.iso.part"
rm "$media/test.iso.part"
run --apply
# Simulate a new-format interrupted publication.
printf '%s\t%s\n' "$media/test.iso" ventoy-123456789abc.part >"$backup.publish"
echo short >"$media/ventoy-123456789abc.part"
run --apply
test ! -e "$media/ventoy-123456789abc.part"
cmp image "$media/test.iso"
test ! -e "$backup"
test ! -e "$backup.publish"
# Preflight and staging must agree on a symlink's target size.
mv image release-with-long-name.iso
ln -s release-with-long-name.iso image
echo outdated >"$media/test.iso"
run --doctor
run --apply
cmp image "$media/test.iso"
policy=$media/ventoy/ventoy.json
printf '{"control":[{"VTOY_SECURE_BOOT_PO\rLICY":"1"}]}\n' >"$policy"
reject run --doctor
reject run --apply
printf '{"control":[{"VTOY_SECURE_BOOT_POLICY":"1"}]}\r\n' >"$policy"
run --doctor
echo corrupt >image
reject run --doctor
echo '{}' >"$media/ventoy/ventoy.json"
reject run --apply
echo '{"control":[{"VTOY_SECURE_BOOT_POLICY":"1"}]}' >"$media/ventoy/ventoy.json"

# Cross-platform sidecar contract: one digest with an optional matching name.
cat >bin/curl <<'EOF'
#!/bin/sh
for last do :; done
case "$last" in
    https://example.org/) echo '<a href="tool.iso">' ;;
    https://example.org/tool.iso.sha256) cat "$lab/sidecar" ;;
    *) exit 2 ;;
esac
EOF
chmod +x bin/curl
printf 'version: 2\nsources:\n  custom: {provider: sidecar, base: "https://example.org", selector: "^tool[.]iso$", file: tool.iso}\n' >"$manifest"
digest=$(fixture_hash image)
echo "$digest" >sidecar
run --check
printf '%s  tool.iso\r\n' "$digest" >sidecar
run --check
echo "$digest  other.iso" >>sidecar
reject run --check
echo "$digest  other.iso" >sidecar
reject run --check

# Resolve several sources in one pass. Test numeric ordering and ensure the
# English x64 row wins over other languages and architectures.
cat >bin/curl <<'EOF'
#!/bin/sh
for last do :; done
case "$last" in
    https://example.org/SHA256SUMS)
        printf '%s  %s\n' "$digest" tool-10.iso "$digest" tool-9.iso ;;
    https://www.microsoft.com/en-us/software-download/windows11)
        printf '<td>%s</td><td>%s</td>\n' 'English Arm64' "$other" 'English International 64-bit' "$other" 'English 64-bit' "$digest" ;;
    https://go.microsoft.com/fwlink/*)
        echo "https://software-static.download.prss.microsoft.com/example/$release" ;;
    *) exit 2 ;;
esac
EOF
cat >"$manifest" <<EOF
version: 2
sources:
  tools: {provider: sums, base: 'https://example.org', selector: '^tool-[0-9]+[.]iso$', file: Tools.iso}
  windows-11-amd64: {download: iso}
  windows-server-2025-eval: {selector: server.iso, approved-sha256: '$digest'}
EOF
release=server.iso
other=$(fixture_hash "$manifest")
export release digest other
cp image "$media/Windows 11 x64 (en-US).iso"
run --check >result.log
grep -F 'Available: tool-10.iso' result.log
grep -F 'Current:' result.log | grep -F '(Windows-11-x64-en-US)'
grep -F 'Available: server.iso' result.log
release=new-server.iso reject run --check
grep -q 'Server 2025 Eval download' failure.log
unset release other
rm "$media/Windows 11 x64 (en-US).iso"

# Exercise the actual converter and a forged USB receipt against deterministic metadata.
dd if=/dev/zero bs=4096 count=2 status=none | zstd -q >raw.zst
digest=$(fixture_hash raw.zst)
printf 'version: 2\nsources:\n  talos-amd64: {file: Test.qcow2}\n' >"$manifest"
# A restricted tool path simulates a missing converter. No actual disk is supplied.
mkdir limited empty
# posh uses external printf even when the harness has a shell builtin.
ln -s /usr/bin/printf limited/printf
for tool in id uname stat dirname realpath tr grep sed cut awk cat date python3 jq sha256sum sha512sum curl findmnt flock df sync mktemp sort cmp zstd sh readlink wc head tail; do
    ln -s "$(command -v "$tool")" "limited/$tool"
done
PATH=$lab/limited reject cli --install "$lab/empty" "$lab/no-device"
grep -F 'Missing command: qemu-img' failure.log
# Check the production space guard without requiring a large CI filesystem.
# Only this 8 KiB conversion uses the synthetic scratch-space report.
cat >bin/df <<'EOF'
#!/bin/sh
for last do :; done
if [ "$last" = "$TMPDIR" ] || [ "$last" = "$lab/state/$id" ]; then
    printf 'Filesystem blocks used available\nscratch 1 0 %s\n' "${fixture_free:-17179869184}"
else
    exec "$real_df" "$@"
fi
EOF
chmod +x bin/df
cat >bin/curl <<'EOF'
#!/bin/sh
set -eu
for last do :; done
case "$last" in
    https://api.github.com/repos/siderolabs/talos/releases/latest) cat "$lab/release" ;;
    https://github.com/siderolabs/talos/releases/download/v1.2.3/metal-amd64.raw.zst)
        args=" $* "
        while [ "$1" != --output ]; do shift; done
        echo attempt >> "$lab/attempts"
        if [ -e "$lab/corrupt" ]; then
            test ! -s "$2" || exit 1
            tr '\000' x < "$lab/raw.zst" > "$2"
            exit 0
        fi
        if [ -e "$lab/progress" ]; then
            case "$args" in *" --continue-at - "*) ;; *) exit 1 ;; esac
            offset=$(stat -c %s "$2")
            if [ "$offset" -lt 3 ] || [ -e "$lab/limit" ]; then
                dd if="$lab/raw.zst" bs=1 count=1 skip="$offset" status=none >> "$2"
                exit 18
            fi
            tail -c "+$((offset + 1))" "$lab/raw.zst" >> "$2"
            exit 0
        fi
        if [ -e "$lab/interrupt" ]; then head -c 4 "$lab/raw.zst" >"$2"; exit 18; fi
        if [ -s "$2" ]; then
            [ "$(stat -c %s "$2")" = 4 ] || exit 1
            case "$args" in *" --continue-at - "*) ;; *) exit 1 ;; esac
            tail -c +5 "$lab/raw.zst" >>"$2"
        else
            cp "$lab/raw.zst" "$2"
        fi ;;
    *) exit 2 ;;
esac
EOF
chmod +x bin/curl
cat >release <<EOF
{"draft":false,"prerelease":false,"tag_name":"v1.2.3","assets":[{"name":"metal-amd64.raw.zst","size":$(stat -c %s raw.zst),"digest":"sha256:$digest","browser_download_url":"https://github.com/siderolabs/talos/releases/download/v1.2.3/metal-amd64.raw.zst"}]}
EOF
target=$media/Test.qcow2
forge() {
    echo dummy >"$target"
    echo "$digest $(fixture_hash "$target")" >"$target.source"
    cp "$target.source" "$target.source.part"
    reject run --write-lock
}
forge
grep -q 'Cannot lock' failure.log
fixture_free=1073741824 reject run --apply
grep -q 'Insufficient scratch space' failure.log
# A bad complete payload gets one clean restart. Each growing partial
# gets at most three range resumes. A stalled partial stops immediately.
: >attempts
touch corrupt
VENTOY_REFRESH_RESUME=1 reject run --apply
test "$(wc -l <attempts)" -eq 2
grep -q 'attempts=2 status=76' "$media/ventoy-updater.log"
test -z "$(find state -name '*.download.part*' -print -quit)"
rm corrupt
touch progress limit
: >attempts
reject run --apply
test "$(wc -l <attempts)" -eq 4
grep -q 'attempts=1 status=77' "$media/ventoy-updater.log"
test -z "$(ls -A scratch)"
rm limit "$media/ventoy-updater.log"
: >attempts
run --apply
test "$(wc -l <attempts)" -eq 4
test ! -e "$media/ventoy-updater.log"
rm progress "$target"
: >attempts
touch interrupt
export VENTOY_REFRESH_RESUME=1
reject run --apply
grep -q 'Kept owned partial' failure.log
test "$(wc -l <attempts)" -eq 2
rm interrupt
# Shared scratch and state can cover conversion plus only the missing bytes.
fixture_free=$((14 * 1073741824 + 536870912 + $(stat -c %s raw.zst) - 4))
export fixture_free
run --apply
unset fixture_free
unset VENTOY_REFRESH_RESUME
qemu-img check -q -f qcow2 "$target"
run --write-lock
cp "$target" .
VENTOY_LOCK_SOURCE=$lab PATH=$lab/limited reject cli --install --locked "$lab/empty" "$lab/no-device"
grep -F 'Media preflight passed' failure.log
forge
VENTOY_LOCK_SOURCE=$lab run --apply --locked
cmp Test.qcow2 "$target"
mv state state-old
reject run --write-lock
run --apply --locked
run --write-lock
test -z "$(ls -A scratch)"
echo 'Offline regression suite passed.'
