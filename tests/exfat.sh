#!/bin/sh
# Optional Linux integration test. No physical disks or host cron files are used.
set -eu
cd "$(dirname "$0")/.."
[ "$(id -u)" = 0 ] || { echo 'Run as root in a disposable Linux environment.' >&2; exit 1; }
if [ "${1:-}" != --isolated ] || [ "$(readlink /proc/self/ns/mnt)" = "$(readlink /proc/1/ns/mnt)" ]; then
    exec unshare --mount --propagation private -- sh tests/exfat.sh --isolated
fi
mount -t tmpfs -o mode=0755 tmpfs /etc/cron.d
# /run may be noexec and too small for the 640 MiB loopback disk.
lab=$(mktemp -d /root/ventoy-loop.XXXXXXXX)
loop='' id=''
cleanup() {
    if mountpoint -q "$lab/media"; then umount "$lab/media" || exit 1; fi
    if [ -n "$loop" ]; then losetup -d "$loop" || exit 1; fi
    if [ -n "$id" ]; then rm -f -- "/run/lock/ventoy-refresh-$id.lock" "/run/ventoy-cron-$id.lock"; fi
    rm -rf -- "$lab"
}
trap cleanup EXIT
install -m 755 ventoy-updater "$lab/"
install -m 644 sh-helpers ventoy-manifest.py "$lab/"
cd "$lab"
mkdir media
truncate -s 640M drive
printf 'label: gpt\ntype=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7\n' | sfdisk --quiet drive
loop=$(losetup --find --show --partscan drive)
part=${loop}p1
udevadm settle
[ -b "$part" ] && [ "$(lsblk -ndo PKNAME "$part")" = "${loop##*/}" ] || exit 1
mkfs.exfat "$part"
udevadm settle
id=$(blkid -p -s PART_ENTRY_UUID -o value "$part")
mount -t exfat "$part" media
mkdir media/ventoy
echo '{"control":[{"VTOY_SECURE_BOOT_POLICY":"1"}]}' >media/ventoy/ventoy.json
echo sample >image
cp image media/TEST.ISO
digest=$(sha256sum <image)
cat >ventoy-manifest.yaml <<EOF
version: 2
sources:
  test:
    provider: local
    path: image
    file: test.iso
    approved-sha256: "${digest%% *}"
    legacy: {file: TEST.ISO, sha: "${digest%% *}"}
EOF
export VENTOY_REFRESH_STATE_DIR="$lab/state"
run() { ./ventoy-updater "$lab/media" "$id" "$@"; }
run --doctor
run --apply
cmp image media/test.iso
chmod 0666 sh-helpers
if run --install-cron 2>unsafe.log; then exit 1; fi
grep -F 'Unsafe ownership or permissions' unsafe.log
test ! -e "/etc/cron.d/ventoy-refresh-$id"
chmod 0644 sh-helpers
echo "# Managed by ventoy-updater.sh for $id" >"/etc/cron.d/ventoy-refresh-$id"
./ventoy-updater --install-cron --with-bootloader "$lab/media" "$id"
grep -q -- '--apply --with-bootloader$' "/etc/cron.d/ventoy-refresh-$id"
run --deploy
grep -F -- " --update $lab/media $id" "/etc/cron.d/ventoy-refresh-$id"
run --install-cron
run --install-cron >repeat.log
grep 'already current' repeat.log
job=/etc/cron.d/ventoy-refresh-$id
grep -F '25 3 * * 0 root ' "$job"
grep -F '/usr/bin/systemd-cat -t ventoy-updater /bin/sh ' "$job"
mv media/test.iso media/old.iso
command_line=$(tail -n1 "$job" | cut -d' ' -f7-)
sh -c "$command_line"
cmp image media/test.iso
echo bad >media/ventoy/ventoy.json
if sh -c "$command_line"; then exit 1; fi
journalctl -t ventoy-updater --no-pager -n 20 | grep -F "Expected the strict Ventoy volume $id"
echo 'exFAT and cron integration passed.'
