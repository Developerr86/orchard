#!/bin/zsh
# Build the J2A kernel with the J1 kit's toolchain (GCC 11.4) and config/j1ap.config, embed build/initramfs,
# append the tree's own s5l8945x-j2a.dtb, and pack build/<name>-staging.bin with the kit's build-staging.sh checks
# (decompressor hook words, DTB placement, bootargs). This is how Orchard ran its tree on the J1 on 2026-11-06
# (devices/j1/README.md). Does not talk to the iPad.
#
# The source is the j2a-bringup branch of Developerr86/linux: OrchardLinux/linux armv7 @30699238 plus the J1
# touch fix, the J2A device tree, the read-only H2FMI/PPN driver, SwissPPNFTL on 8 KiB pages and J2A's NAND node.
#   scripts/build-kernel-j2a.sh [git-ref]          (default: j2a-bringup)  -> build/j2a-staging.bin
#   VARIANT=nandsftl scripts/build-kernel-j2a.sh    the read-only NAND stack: /dev/h2fmi-ro, 16 read-only MTDs,
#     a read-only applesftl0 disk with LwVM partitions, HFS+ (read-only checks) -> build/j2a-nandsftl-staging.bin
#   VARIANT=sftltrace: nandsftl, with apple-sftl-core.c's -EBADMSG sites logging their line (diagnosis).
#   VARIANT=omarchy: the NAND stack plus simpledrm and Omarchy's kernel needs, booting the initramfs into the root on
#     /dev/applesftl0p3 (read-only + tmpfs overlay) -> build/j2a-omarchy-staging.bin
# Orchard's h2fmi (the writer), UBI and mtdblock stay off in both; the plain build has no MTD at all.
set -euo pipefail
ROOT=${0:A:h:h}; cd $ROOT
REF=${1:-j2a-bringup}
REPO=${KERNEL_REPO:-https://github.com/Developerr86/linux.git}
VOL=orchard-linux-armv7          # case-sensitive tree, outside macOS's filesystem
VARIANT=${VARIANT:-}
NAME=j2a${VARIANT:+-$VARIANT}
EXTRA_CFG=""; EXTRA_SYMS=""
# J2A_ZOOM: 1 (the default since 2026-12-04, with the L2 on) the panel's own 1536x2048, Omarchy at scale 2; 2 presents
# 768x1024 at half the cost (smoother, softer).
J2A_ZOOM=${J2A_ZOOM:-1}
[[ $J2A_ZOOM == 1 || $J2A_ZOOM == 2 ]] || { echo "J2A_ZOOM must be 1 or 2"; exit 1; }
OMARCHY_CMDLINE="j2a.root=/dev/applesftl0p3 fbcon=rotate:0 simpledrm.zoom=$J2A_ZOOM"
# Desktop latency, both omarchy kernels: voluntary preemption and a 250 Hz tick (the kit's config is a server's
# no preemption at 100 Hz, so a woken input thread could wait out kernel work in 10 ms steps).
LATENCY_CFG=$'# CONFIG_PREEMPT_NONE is not set\nCONFIG_PREEMPT_VOLUNTARY=y\n# CONFIG_HZ_100 is not set\nCONFIG_HZ_250=y'
# omarchydbg, the measuring boot: the config readable at /proc/config.gz, pressure stall information, scheduler and
# delay accounting, tracepoints (no function tracer: it would cost every call) and the wakeup-latency tracer,
# dynamic debug and a larger log; on the command line, initcall timings, the Z2's debug messages and process
# exec/exit/fork events recorded in the trace buffer from boot.
DEBUG_CFG=$'CONFIG_IKCONFIG=y\nCONFIG_IKCONFIG_PROC=y\nCONFIG_PSI=y\nCONFIG_SCHEDSTATS=y\nCONFIG_TASKSTATS=y\nCONFIG_TASK_DELAY_ACCT=y\nCONFIG_DYNAMIC_DEBUG=y\nCONFIG_ENABLE_DEFAULT_TRACERS=y\nCONFIG_SCHED_TRACER=y\nCONFIG_LOG_BUF_SHIFT=19'
DEBUG_CMDLINE="log_buf_len=4M printk.devkmsg=on initcall_debug apple_z2.dyndbg=+p trace_buf_size=4M trace_event=sched:sched_process_exec,sched:sched_process_exit,sched:sched_process_fork"
case $VARIANT in
  '') ;;
  nandsftl) EXTRA_CFG=$'CONFIG_APPLE_H2FMI_RO=y\nCONFIG_MTD=y\nCONFIG_MTD_APPLE_SFTL=y\n# CONFIG_MTD_APPLE_SFTL_KUNIT_TEST is not set\n# CONFIG_MTD_APPLE_H2FMI is not set\n# CONFIG_MTD_BLOCK is not set\n# CONFIG_MTD_UBI is not set\nCONFIG_PARTITION_ADVANCED=y\nCONFIG_LWVM_PARTITION=y\nCONFIG_HFSPLUS_FS=y'
            EXTRA_SYMS="CONFIG_APPLE_H2FMI_RO CONFIG_MTD CONFIG_MTD_APPLE_SFTL CONFIG_LWVM_PARTITION CONFIG_HFSPLUS_FS" ;;
  # The Omarchy root: the read-only NAND stack, a DRM device for wlroots (simpledrm on iBoot's scanout; apple-sgx
  # is the mini's SGX543MP2 and not this iPad's MP4), what systemd and the desktop expect from Orchard's armv7
  # config, and j2a.root= appended to the device tree's bootargs for the initramfs (initramfs-j2a/init).
  # nandsftl, with every -EBADMSG of apple-sftl-core.c logging its line (applied for this build only, then reverted).
  sftltrace) EXTRA_CFG=$'CONFIG_APPLE_H2FMI_RO=y\nCONFIG_MTD=y\nCONFIG_MTD_APPLE_SFTL=y\n# CONFIG_MTD_APPLE_SFTL_KUNIT_TEST is not set\n# CONFIG_MTD_APPLE_H2FMI is not set\n# CONFIG_MTD_BLOCK is not set\n# CONFIG_MTD_UBI is not set\nCONFIG_PARTITION_ADVANCED=y\nCONFIG_LWVM_PARTITION=y\nCONFIG_HFSPLUS_FS=y'
            EXTRA_SYMS="CONFIG_APPLE_H2FMI_RO CONFIG_MTD CONFIG_MTD_APPLE_SFTL" ;;
  # The accelerometer (LIS331DLH on I2C2) for rotation: st_accel built in, since the image installs no modules.
  omarchy|omarchydbg|omarchygpu) EXTRA_CFG=$'CONFIG_APPLE_H2FMI_RO=y\nCONFIG_MTD=y\nCONFIG_MTD_APPLE_SFTL=y\n# CONFIG_MTD_APPLE_SFTL_KUNIT_TEST is not set\n# CONFIG_MTD_APPLE_H2FMI is not set\n# CONFIG_MTD_BLOCK is not set\n# CONFIG_MTD_UBI is not set\nCONFIG_PARTITION_ADVANCED=y\nCONFIG_LWVM_PARTITION=y\nCONFIG_HFSPLUS_FS=y\nCONFIG_DRM=y\nCONFIG_DRM_SIMPLEDRM=y\nCONFIG_DRM_FBDEV_EMULATION=y\n# CONFIG_FB_SIMPLE is not set\nCONFIG_MEMCG=y\nCONFIG_BPF_SYSCALL=y\nCONFIG_CGROUP_BPF=y\nCONFIG_NAMESPACES=y\nCONFIG_USER_NS=y\nCONFIG_NET_NS=y\nCONFIG_FUSE_FS=y\nCONFIG_ZRAM=y\nCONFIG_CMDLINE_EXTEND=y'$'\n'"$LATENCY_CFG"$'\nCONFIG_MODULES=y\nCONFIG_DRM_APPLE_SGX=m\nCONFIG_BATTERY_APPLE_HDQ=y\nCONFIG_IIO_ST_ACCEL_3AXIS=y\nCONFIG_IIO_ST_ACCEL_I2C_3AXIS=y\nCONFIG_IIO_ST_SENSORS_I2C=y\nCONFIG_IIO_ST_SENSORS_CORE=y'
            EXTRA_SYMS="CONFIG_APPLE_H2FMI_RO CONFIG_MTD CONFIG_MTD_APPLE_SFTL CONFIG_LWVM_PARTITION CONFIG_DRM_SIMPLEDRM CONFIG_DRM_FBDEV_EMULATION CONFIG_MEMCG CONFIG_CMDLINE_EXTEND CONFIG_OVERLAY_FS CONFIG_EXT4_FS CONFIG_IIO_ST_ACCEL_I2C_3AXIS" ;;
  *) echo "unknown VARIANT $VARIANT (none, nandsftl, sftltrace, omarchy, omarchydbg or omarchygpu)"; exit 1 ;;
esac
CMDLINE_WANT=""
case $VARIANT in
  omarchy) CMDLINE_WANT=$OMARCHY_CMDLINE ;;
  omarchydbg) CMDLINE_WANT="$OMARCHY_CMDLINE $DEBUG_CMDLINE"
              EXTRA_CFG+=$'\n'"$DEBUG_CFG"
              EXTRA_SYMS+=" CONFIG_IKCONFIG_PROC CONFIG_PSI CONFIG_SCHEDSTATS CONFIG_TASK_DELAY_ACCT CONFIG_DYNAMIC_DEBUG CONFIG_SCHED_TRACER" ;;
  # (omarchygpu was GPU milestone 1's kernel; every omarchy kernel now has apple-sgx as modules: see below.)
  omarchygpu) CMDLINE_WANT="$OMARCHY_CMDLINE $DEBUG_CMDLINE"
              EXTRA_CFG+=$'\n'"$DEBUG_CFG"
              EXTRA_SYMS+=" CONFIG_IKCONFIG_PROC CONFIG_PSI CONFIG_DYNAMIC_DEBUG" ;;
esac
[[ -n $CMDLINE_WANT ]] && { EXTRA_CFG+=$'\n'"CONFIG_CMDLINE=\"$CMDLINE_WANT\""; EXTRA_SYMS+=" CONFIG_PREEMPT_VOLUNTARY CONFIG_HZ_250"; }
[[ -d build/initramfs ]] || { echo "no build/initramfs"; exit 1; }
[[ -f build/j1-boot.bin ]] || { echo "no build/j1-boot.bin"; exit 1; }

cat config/j1ap.config > build/$NAME.config
cat >> build/$NAME.config <<CFG
CONFIG_INITRAMFS_SOURCE="/work/build/initramfs /work/initramfs.list"
CONFIG_INITRAMFS_ROOT_UID=$(id -u)
CONFIG_INITRAMFS_ROOT_GID=$(id -g)
$EXTRA_CFG
CFG

mkdir -p build/logs
echo "==> source $REPO $REF into volume $VOL"
docker run --rm -e REF=$REF -e REPO=$REPO -e UIDGID=$(id -u):$(id -g) -v $VOL:/src alpine:3.20 sh -c '
  set -e
  apk add -q git >/dev/null
  git config --global --add safe.directory /src/linux
  if [ ! -f /src/linux/Makefile ]; then
    git clone -q --depth 1 --branch "$REF" "$REPO" /src/linux
  fi
  cd /src/linux
  [ "$(git rev-parse --abbrev-ref HEAD)" = "$REF" ] || { echo "the tree in the volume is on $(git rev-parse --abbrev-ref HEAD), not $REF"; exit 1; }
  [ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "the tree in the volume has uncommitted changes"; git status --short; exit 1; }
  echo "tree $(git rev-parse HEAD) $(git log -1 --format=%s)"
  chown -R "$UIDGID" /src'
echo "==> compile $REF (log: build/logs/kernel.log)"
docker run --rm -i -u $(id -u):$(id -g) -e HOME=/tmp -e NAME=$NAME -e EXTRA_SYMS="$EXTRA_SYMS" -e CMDLINE_WANT="$CMDLINE_WANT" -v "$ROOT:/work" -v $VOL:/src -w /work j1-kit-build \
  bash -s > build/logs/kernel.log 2>&1 <<'SH' || { tail -40 build/logs/kernel.log; exit 1; }
set -euo pipefail
T=/src/linux
# The NAND driver must not contain a program, erase or data-in path (see the file's header).
if grep -nE '0x8a|0x17|0x6a|0xd7|0x80, *0x|ro_sdr_transmit|data_in' $T/drivers/misc/apple-h2fmi-ro.c; then
  echo 'apple-h2fmi-ro.c: write-side opcode or path found'; exit 1; fi
make -C $T -s multi_v7_defconfig
$T/scripts/kconfig/merge_config.sh -m -O $T $T/.config /work/build/$NAME.config
make -C $T -s olddefconfig
for s in CONFIG_ARCH_APPLE_S5L CONFIG_SERIAL_EARLYCON CONFIG_USB_CDC_COMPOSITE CONFIG_TOUCHSCREEN_APPLE_Z2 CONFIG_BRCMFMAC_USB CONFIG_ARM_APPENDED_DTB CONFIG_PHY_APPLE_S5L_USB CONFIG_USB_DWC2_PERIPHERAL $EXTRA_SYMS; do
  grep -q "^$s=y" $T/.config || { echo "config: $s is not =y"; exit 1; }
done
if [ "$NAME" = j2a-nandsftl ] || [ "$NAME" = j2a-omarchy ] || [ "$NAME" = j2a-omarchydbg ] || [ "$NAME" = j2a-omarchygpu ] || [ "$NAME" = j2a-sftltrace ]; then
  # MTD on for the read-only lanes only: no Orchard NAND writer, no UBI, no block layer on top.
  for s in CONFIG_MTD_APPLE_H2FMI CONFIG_MTD_UBI CONFIG_MTD_BLOCK CONFIG_MTD_BLOCK_RO CONFIG_MTD_APPLE_SFTL_KUNIT_TEST; do
    grep -q "^$s=[ym]" $T/.config && { echo "config: $s must stay off"; exit 1; }
  done
else
  grep -q '^CONFIG_MTD=y' $T/.config && { echo 'config: CONFIG_MTD must stay off'; exit 1; }
fi
# Report kit-fragment symbols that this tree does not know (they would be silently dropped).
if [ "$NAME" = j2a-omarchy ] || [ "$NAME" = j2a-omarchydbg ] || [ "$NAME" = j2a-omarchygpu ]; then
  grep -q '^CONFIG_FB_SIMPLE=y' $T/.config && { echo 'config: FB_SIMPLE must be off so simpledrm takes the framebuffer'; exit 1; }
  grep -q '^CONFIG_DRM_SIMPLEDRM=y' $T/.config || { echo 'config: DRM_SIMPLEDRM is not =y'; exit 1; }
  # simpledrm turns the scanout itself (the DT's rotation), so fbcon must not turn it again; zoom=2 presents 768x1024
  grep -qxF "CONFIG_CMDLINE=\"$CMDLINE_WANT\"" $T/.config || { echo 'config: CMDLINE'; exit 1; }
fi
grep -oE '^CONFIG_[A-Z0-9_]+=' /work/build/$NAME.config | tr -d = | sort -u | while read s; do
  grep -qE "^($s=|# $s is not set)" $T/.config || echo "note: $s not in tree's Kconfig result"
done
cp $T/.config /work/build/$NAME.kernel.config
F=$T/drivers/mtd/apple-sftl-core.c
if [ "$NAME" = j2a-sftltrace ]; then
  cp $F /tmp/sftl-core.orig
  trap 'cp /tmp/sftl-core.orig $F' EXIT     # the tree stays the committed one
  sed -i -E 's/return -EBADMSG;/return SFTL_BAD();/; s/(ret|status) = -EBADMSG;/\1 = SFTL_BAD();/' $F
  sed -i '1a #define SFTL_BAD() ({ pr_warn("apple-sftl: EBADMSG at core.c:%d (%s)\\n", __LINE__, __func__); -EBADMSG; })' $F
  grep -c 'SFTL_BAD()' $F
fi
make -C $T -j"$(nproc)" zImage apple/s5l8945x-j2a.dtb
cp $T/arch/arm/boot/zImage /work/build/zImage
cp $T/arch/arm/boot/dts/apple/s5l8945x-j2a.dtb /work/build/s5l8945x-j2a.dtb
# The GPU, apple-sgx, as modules in every omarchy kernel: the root image's j2a-gpu service loads them once the USB
# console is up (built in, apple-sgx would probe before the gadget). build/gpu-modules/<name>/ pairs them with this
# kernel.
case $NAME in j2a-omarchy|j2a-omarchydbg|j2a-omarchygpu)
  grep -q '^CONFIG_DRM_APPLE_SGX=m' $T/.config || { echo 'config: DRM_APPLE_SGX is not =m'; exit 1; }
  # Only the GPU's modules (multi_v7's other =m modules are not wanted): apple-sgx and the helpers it selected as =m.
  kos=drivers/gpu/drm/apple-sgx/apple-sgx.ko
  # the battery gauge (bq27540 over HDQ on UART5): voltage, current, temperature, charge
  grep -q '^CONFIG_BATTERY_APPLE_HDQ=m' $T/.config && kos="$kos drivers/power/supply/apple-hdq-battery.ko"
  grep -q '^CONFIG_DRM_SCHED=m' $T/.config && kos="drivers/gpu/drm/scheduler/gpu-sched.ko $kos"
  grep -q '^CONFIG_DRM_GEM_DMA_HELPER=m' $T/.config && kos="drivers/gpu/drm/drm_dma_helper.ko $kos"
  make -C $T -j"$(nproc)" $kos
  rm -rf /work/build/gpu-modules/$NAME && mkdir -p /work/build/gpu-modules/$NAME
  for k in $kos; do cp $T/$k /work/build/gpu-modules/$NAME/; done
  ls -l /work/build/gpu-modules/$NAME ;;
esac
arm-linux-gnueabihf-gcc --version | head -1
SH
DTB=build/s5l8945x-j2a.dtb
grep -E '^tree |^note:' build/logs/kernel.log || true

python3 -I - build/zImage $DTB build/j1-zImage-dtb <<'PY'
import sys
from pathlib import Path
z = Path(sys.argv[1]).read_bytes(); dtb = Path(sys.argv[2]).read_bytes()
assert dtb[:4] == bytes.fromhex("d00dfeed"), "dtb magic"
out = z + bytes((8 - len(z) % 8) % 8) + dtb      # the decompressor reads the FDT at _edata
Path(sys.argv[3]).write_bytes(out)
print(f"zImage {len(z)} bytes + dtb {len(dtb)} -> {len(out)}")
PY
# The kit's packer and checks, unchanged; then name the result for this board.
bash scripts/build-staging.sh
mv build/j1-staging.bin build/$NAME-staging.bin
shasum -a 256 build/j1-boot.bin build/zImage $DTB build/$NAME-staging.bin | sed "s|$ROOT/||; s|  .*/|  |" > build/$NAME-SHA256SUMS
cat build/$NAME-SHA256SUMS
