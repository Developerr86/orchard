#!/bin/zsh
# J2A (iPad3,3) version of build-initramfs.sh, for macOS + Docker. Same steps; the inputs come from
# ../ios-files (read from this iPad's iOS 9.3.6):
#   J2a.mtprops  byte-identical to the kit's J1.mtprops, installed under the J1 name the tools use
#   mike.trx / mike.txt  byte-identical to the kit's
#   mtcal.bin    IODeviceTree:/arm-io/spi1/multi-touch multi-touch-calibration (== the Z2 driver's copy)
#   wlan-mac.bin IODeviceTree:/arm-io/usb1-complex/usb1-ehci/wlan local-mac-address (6 bytes)
# Does not talk to the iPad.
set -euo pipefail
ROOT=${0:A:h:h}; cd $ROOT
IOS=$ROOT/../ios-files; OUT=$ROOT/build/initramfs; DL=$ROOT/build/dl
BB_APK=busybox-static-1.37.0-r31.apk
BB_URL=https://dl-cdn.alpinelinux.org/alpine/v3.24/main/armhf/$BB_APK
indocker() { docker run --rm -i -u $(id -u):$(id -g) -e HOME=/tmp -v "$ROOT:/work" -w /work j1-kit-build "$@"; }

for f in J2a.mtprops mike.trx mike.txt mtcal.bin wlan-mac.bin; do [[ -s $IOS/$f ]] || { echo "no $IOS/$f"; exit 1; }; done
[[ $(wc -c < $IOS/mtcal.bin) -eq 1024 ]] || { echo "calibration is not 1024 bytes"; exit 1; }
mac=$(python3 -I -c "import sys;print(open(sys.argv[1],'rb').read().hex(':'))" $IOS/wlan-mac.bin)
[[ $mac =~ '^([0-9a-f]{2}:){5}[0-9a-f]{2}$' ]] || { echo "bad mac $mac"; exit 1; }

rm -rf $OUT; mkdir -p $OUT $DL
cp -a initramfs/. $OUT/
mkdir -p $OUT/{dev,proc,sys,tmp,root,var/log,lib/firmware/brcm}
# J2A /init: the kit's busybox init unless j2a.root= names a root to switch to (initramfs-j2a/init).
install -m 0755 initramfs-j2a/init $OUT/init
echo j2a > $OUT/etc/hostname
sed -i '' 's/J1: rcS done/J2A: rcS done/' $OUT/etc/init.d/rcS
# rcS runs once: /init runs it, and busybox init's sysinit runs it again when /init falls back to the kit's shell.
python3 -I - $OUT/etc/init.d/rcS <<'PY2'
import sys
from pathlib import Path
p = Path(sys.argv[1]); lines = p.read_text().splitlines(keepends=True)
assert lines[0].startswith('#!')
guard = '[ -e /run/j2a-rcS.done ] && exit 0\n'
if guard not in lines:
    lines.insert(1, guard)
    lines.append(': > /run/j2a-rcS.done\n')
p.write_text(''.join(lines))
PY2

[[ -f $DL/$BB_APK ]] || { curl -fsSL --retry 3 -o $DL/$BB_APK.partial $BB_URL && mv $DL/$BB_APK.partial $DL/$BB_APK; }
tmp=$(mktemp -d); tar -xzf $DL/$BB_APK -C $tmp 2>/dev/null || true
cp $tmp/bin/busybox.static $OUT/bin/busybox 2>/dev/null || cp $tmp/bin/busybox $OUT/bin/busybox
rm -rf $tmp; chmod 755 $OUT/bin/busybox

echo "==> tools (static, armhf)"
indocker sh -c 'set -e; for t in z2-boot-j1 devmem i2creg; do arm-linux-gnueabihf-gcc -static -O2 -Wall -o build/initramfs/bin/$t tools/$t.c; done'

echo "==> iw, wpa_supplicant"
indocker python3 scripts/fetch-wifi-userland.py

echo "==> firmware from this iPad"
cp $IOS/J2a.mtprops $OUT/lib/firmware/J1.mtprops
cp $IOS/mtcal.bin $OUT/lib/firmware/j1-mtcal.bin
python3 -I cascadia/trx-add-nvram.py $IOS/mike.trx $IOS/mike.txt $OUT/lib/firmware/brcm/brcmfmac4330.bin $mac
file $OUT/bin/busybox $OUT/bin/z2-boot-j1 | sed "s|$OUT/||"
du -sh $OUT
echo "ok: build/initramfs"
