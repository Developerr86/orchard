#!/bin/zsh
# The Omarchy A armv7h root as an 8 GiB ext4 image for the iPad3,3's LwVM partition 3 (2,097,152 4 KiB blocks).
#
# Input: public-root/rootfs.tar.zst (omarchy-a's base root through its release/public_root.build). The filesystem
# follows Orchard's boot/root-image recipe (the same mke2fs.conf features, -m 0, -L root, fully initialised inode
# tables and journal, e2fsck -fn), sized to the partition instead of to the content.
# J2A additions, all local to this image (device-specific, never published):
#   - the unit's BCM4330 firmware (the trx with its NVRAM and MAC) in /usr/lib/firmware/brcm, as in the initramfs;
#   - touch: the kit's z2-boot-j1 with J1.mtprops and the unit's calibration, as j2a-touch.service;
#   - root autologin on the USB serial console (ttyGS0) for bring-up; the root is a RAM overlay anyway;
#   - /etc/orchard/j2a-image.json naming what this is.
# Output: /root.img in the Docker volume omarchy-j2a-stage, its sha256 and the allocated-block map here.
# Does not talk to the iPad.
set -euo pipefail
HERE=${0:A:h}; KIT=${HERE:h}
cd $HERE
[[ -f public-root/rootfs.tar.zst ]] || { echo "no public-root/rootfs.tar.zst"; exit 1; }
[[ -f $KIT/build/initramfs/lib/firmware/brcm/brcmfmac4330.bin ]] || { echo "no initramfs brcm firmware"; exit 1; }
rm -f omarchy-j2a-root.img.sha256 omarchy-j2a-root.map.json
mkdir -p logs
docker volume create omarchy-j2a-stage >/dev/null
docker run --rm -i --platform linux/arm64 \
  -v omarchy-j2a-stage:/work -v "$HERE/public-root:/inputs:ro" -v "$KIT/build/initramfs/lib/firmware/brcm:/brcm:ro" -v "$KIT/build/initramfs:/initramfs:ro" \
  -v "$HERE:/out" debian:trixie-slim bash -s <<'SH' 2>&1 | tee logs/root-image.log
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq >/dev/null && apt-get install -y -qq --no-install-recommends e2fsprogs zstd tar python3 >/dev/null
BLOCK=4096 BLOCKS=2097152          # 8 GiB: LwVM partition 3, sectors 5644294..7741445
rm -rf /work/stage && mkdir -p /work/stage
zstd -dc /inputs/rootfs.tar.zst | tar -x --numeric-owner -p --xattrs --xattrs-include='*' -C /work/stage
S=/work/stage
test -x $S/usr/lib/systemd/systemd && test -L $S/lib
# --- J2A additions ---
install -d -m 0755 $S/usr/lib/firmware/brcm
install -m 0644 /brcm/brcmfmac4330.bin $S/usr/lib/firmware/brcm/brcmfmac4330.bin
# Touch: the kit's Z2 bootloader (static armhf) with the unit's firmware and calibration, as a service that
# stays running (the kernel keeps the digitizer only while it is) and is restarted if it exits.
install -d -m 0755 $S/usr/lib/j2a
install -m 0755 /initramfs/bin/z2-boot-j1 $S/usr/lib/j2a/z2-boot-j1
install -m 0644 /initramfs/lib/firmware/J1.mtprops $S/usr/lib/firmware/J1.mtprops
install -m 0644 /initramfs/lib/firmware/j1-mtcal.bin $S/usr/lib/firmware/j1-mtcal.bin
cat > $S/usr/lib/systemd/system/j2a-touch.service <<'EOF'
[Unit]
Description=J2A: boot the Z2 touch digitizer and keep it (z2-boot-j1)
ConditionPathExists=/dev/hx-touch

[Service]
ExecStart=/usr/lib/j2a/z2-boot-j1
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF
install -d -m 0755 $S/etc/systemd/system/multi-user.target.wants
ln -sf /usr/lib/systemd/system/j2a-touch.service $S/etc/systemd/system/multi-user.target.wants/j2a-touch.service
install -d -m 0755 $S/etc/systemd/system/serial-getty@ttyGS0.service.d
cat > $S/etc/systemd/system/serial-getty@ttyGS0.service.d/10-j2a-autologin.conf <<'EOF'
# J2A bring-up: root on the USB serial console without a password. Only the USB cable reaches ttyGS0,
# and the root is a RAM overlay over a read-only partition. Remove this file to require a login.
[Service]
ExecStart=
ExecStart=-/sbin/agetty -o '-p -f -- \\u' --noclear --autologin root - $TERM
EOF
# The root is read-only with a RAM overlay, so whatever a boot builds into /etc or /var is gone at power-off.
#  - omarchy-pacman-init rebuilt pacman's keyring on every boot: 4 min 13 s of CPU on the A5X (2026-12-02).
#    Masked: pacman cannot install onto the read-only root anyway.
#  - ConditionNeedsUpdate units (ldconfig 21 s, hwdb, journal catalog...) ran on every boot because /etc/.updated
#    and /var/.updated never persist. Stamp them as systemd-update-done does: /usr's mtime as TIMESTAMP_NSEC, and
#    as the files' own mtime.
ln -sf /dev/null $S/etc/systemd/system/omarchy-pacman-init.service
rm -f $S/etc/systemd/system/multi-user.target.wants/omarchy-pacman-init.service
python3 - "$S" <<'PY'
import os, sys
root = sys.argv[1]
ns = os.stat(os.path.join(root, "usr")).st_mtime_ns
for d in ("etc", "var"):
    f = os.path.join(root, d, ".updated")
    with open(f, "w") as out:
        out.write("# This file was created by systemd-update-done. Its only purpose is to hold a\n"
                  "# timestamp of the time this directory was updated. See man:systemd-update-done.service(8).\n"
                  f"TIMESTAMP_NSEC={ns}\n")
    os.utime(f, ns=(ns, ns))
print("stamped /etc/.updated and /var/.updated with /usr's mtime", ns)
PY
install -d -m 0755 $S/etc/orchard
cat > $S/etc/orchard/j2a-image.json <<'EOF'
{"board": "j2a", "kind": "experimental bring-up root, hand-built (not orchard build)",
 "root": "/dev/applesftl0p3 read-only + tmpfs overlay (initramfs j2a.root=)",
 "source": "omarchy-a base + release/public_root.build, armv7h", "date": "2026-12-02"}
EOF
echo "stage: $(du -sh --apparent-size $S | cut -f1) apparent, $(find $S -xdev | wc -l) entries"
# --- the filesystem, as orchard's boot/root-image recipe makes it ---
cat > /work/mke2fs.conf <<'EOF'
[defaults]
	base_features = sparse_super,large_file,filetype,resize_inode,dir_index,ext_attr
	default_mntopts = acl,user_xattr
	enable_periodic_fsck = 0
	blocksize = 4096
	inode_size = 256
	inode_ratio = 16384
[fs_types]
	ext4 = {
		features = has_journal,extent,huge_file,flex_bg,metadata_csum,metadata_csum_seed,64bit,dir_nlink,extra_isize,orphan_file
	}
EOF
rm -f /work/root.img
MKE2FS_CONFIG=/work/mke2fs.conf mke2fs -q -F -t ext4 -b $BLOCK -m 0 -L root \
  -E nodiscard,lazy_itable_init=0,lazy_journal_init=0 -d $S /work/root.img $BLOCKS
e2fsck -fn /work/root.img
python3 - <<'PY'
import json, re, subprocess
text = subprocess.run(['dumpe2fs', '/work/root.img'], check=True, capture_output=True, text=True).stdout
total = int(re.search(r'^Block count:\s+(\d+)', text, re.M)[1]); free = int(re.search(r'^Free blocks:\s+(\d+)', text, re.M)[1])
frees = []
for line in re.findall(r'^\s+Free blocks: (.*)$', text, re.M):
    for part in filter(None, (p.strip() for p in line.split(','))):
        a, _, b = part.partition('-'); frees.append((int(a), int(b or a)))
frees.sort(); used, at = [], 0
for a, b in frees:
    if a > at: used.append([at, a - at])
    at = b + 1
if at < total: used.append([at, total - at])
n = sum(c for _, c in used)
assert n == total - free, (n, total, free)
json.dump({'format': 1, 'block_size': 4096, 'blocks': total, 'used_blocks': n, 'ranges': used}, open('/out/omarchy-j2a-root.map.json', 'w'))
print(f'blocks {total}, used {n} ({n*4096/2**30:.2f} GiB) in {len(used)} ranges; features:',
      re.search(r'^Filesystem features:\s+(.*)$', text, re.M)[1])
PY
# The image stays in the Docker volume (omarchy-j2a-stage:/root.img): Docker Desktop's file sharing cannot keep it
# sparse on the Mac. kit/omarchy-build/write-root.sh streams its used ranges from there.
sha256sum /work/root.img | sed 's|/work/root.img|omarchy-j2a-root.img|' > /out/omarchy-j2a-root.img.sha256
cat /out/omarchy-j2a-root.img.sha256
rm -rf /work/stage
SH
