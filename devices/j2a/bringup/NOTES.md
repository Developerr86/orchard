# Omarchy A on iPad 3 (iPad3,3 / J2A): bring-up lab notes

Goal: bring up OrchardLinux's Omarchy A on the user's iPad3,3 (A5X, GSM, iOS 9.3.6 13G37,
semi-tethered jailbreak). The reference is the iPad mini 1 (P105) route, written up in Orchard's
`docs/bring-up/p105-16gb.md`, and Cascadia's iPad3,1 (J1) RAM boot.

## 2026-12-02: keys and device-tree diff

**Keys.** Source: `tihmstar/fwkeydb` (`keys/firmware/<ProductType>/0x8945/<build>`), saved in
`keys/`. These cover iBSS, iBEC, DeviceTree, kernelcache, LLB, iBoot and the root/ramdisk DMGs for
iPad3,3 13G37 and iPad3,1 13G36. Every key decrypts correctly: the iBSS and iBEC begin with ARM
vectors and the DeviceTree parses. The SHA-1 "digests" in fwkeydb are not plain file hashes, so
don't use them as a check. The Apple Wiki returns 403 to scripted clients.

**IPSW members.** Extracted with `tools/rzip.py` (HTTP range requests, no full download). The
SHA-256 of all eight files matches what Orchard pins in `devices/{j1,j2a}/boot.json`. Both iBSS
and both iBEC are **iBoot-2817.60.2**, so the J1 iBEC patch offsets in Cascadia's boot kit should
apply to J2A after a check.

**Device tree.** `tools/img3adt.py adt` dumps each tree to `ipsw/*/adt.txt`. `ipsw/adt-diff.txt`
compares them with phandles resolved. Result: J2A is J1 plus the cellular parts:
- Extra nodes: `/baseband` (`baseband,n90`), `/arm-io/uart1` (0x2600000, IRQ 22) and
  `/arm-io/usb0-complex/usb0-ehci/hsic-baseband` (port 2).
- Other changes are identity and product values only: compatible `J2aAP`, model, target-type,
  USB product-id 0x12a6, publish-criteria, tethering and GPS flags.
- No other node differs: PMGR, GPIO, I2C/PMU, SPI1/touch, CLCD/eDP, flash-controller0 and USB1 (Wi-Fi) are all the same.

Pins the baseband uses. Linux GPIO number = (ADT hi byte × 8) + low byte, checked against the
J1 DTS (touch reset 0x1407 → 167):
- GPIO 2 bb_rst, 38 hsic device_ready, 45 radio_on, 46 reset_det, 48 bb_diag_ready,
  59 bb_gpio, 60 hsic_ready, 82/84 uart1 tx/rts, 98 hsic host_ready.
- PMU GPIO 4 bb_on and 10 bb_usb_mux; PMU LDO 0x20e bb_ldo.

None of these collide with the pins the J1 DTS uses: GPIO 41, 57, 66, 70, 75, 79, 166, 167 and
PMU 2, 13. A `s5l8945x-j2a.dts` can therefore be the J1 DTS with a new compatible/model and the
baseband left off.

**NAND.** `flash-controller0` uses the same six register windows and IRQs 33/34 as the P105. Its
`disk` child is all zero placeholders (#ce, blocks-cau, page bytes, ppn-features…), because iBoot
fills them in at boot. The real values for the 32 GB layout must come from the running iOS
IODeviceTree, which needs an IOKit probe because there is no `ioreg` on the device.

**Disk layout.** `device/lwvm-lba0.bin` is LwVM LBA 0, read from /dev/rdisk0. Chunks are 32 MiB.
System is chunks 1–77 and Data is chunks 78–946, both contiguous, with no free chunks.

## Next
1. Build a J2A DTB from the J1 DTS and RAM-boot it with Cascadia's J1 boot kit method (kloader +
   patched iBSS, patched iBEC, loader). Check that the iBEC patch offsets match the 13G37 iBEC.
2. ~~IOKit probe of the live NAND properties.~~ Done (below). Still open: read the VFL headers raw
   from a RAM-booted Linux to fill in the rest of the SFTL geometry.

## 2026-12-02: live NAND probe (iOS 9.3.6, read-only)

`probe/nandprobe.c` reads only the IORegistry: no user client, no flash I/O. Build it with
`probe/build.sh`, copy it to the iPad over SSH with `cat`, run it, and delete it. The output is in
`probe/out/nandprobe-ipad3.txt`.

Stack: AppleIOPFMI → IOFlashStorageDevice → partition @4 "Filesystem" → **AppleSwissPPNFTL**
(ppn-ftl-ver 2) → IOFlashBlockDevice → disk0 (32,000,000,000 B) → LwVM. This is the same FTL as on
the P105.

| | iPad3,3 (this unit) | P105 16 GB | P105 64 GB |
|---|---|---|---|
| Packages / CE bitmap | 4 Hynix PPN 1.6 (`ppn-spec-version 0x10006`, fw `020076P`), `ce-bitmap 0x303`: CE0+CE1 on each bus | 2, `0x101`: CE0 only | 2 |
| CAUs | 2 per package (`caus-ce 2`), **4 per bus, 8 lanes** | 2 per bus, 4 lanes | 8 per bus, 16 lanes |
| Blocks per CAU | 2048 | 1064 | 2088 |
| Pages per block | 256 MLC, 128 SLC | 256 | 128 |
| Page | **8192 data + 32 spare (8224 raw)**, 4 KiB logical → 2 logical pages per physical page | 16384 (+64), 4 per page | 16384 |
| Exported logical pages | 32e9 / 4096 = **7,812,500** | 3,906,250 | 15,625,000 |

Other values: #databus 2, block-bits 11, page-bits 8, cau-bits 3, meta-per-logical-page 16,
bbt-format 10, max transaction 512 pages. Timings per package: tRC/tWC 20, tREA 12, tWP/tRP 8, tWH/tREH 5.

What this means for OrchardLinux/linux `armv7`:
- `mtd-apple-h2fmi`: `H2FMI_PAGE_RAW/DATA` are fixed at 16 KiB with 4 chunks, and
  `h2fmi_parse_geometry` rejects any other raw size, so this NAND is refused at probe.
  `H2FMI_CE` is fixed at 0, because addressing an absent CE wedges the FMC on the P105. Here CE1 is
  populated on both buses, so CE selection has to become per-package.
- `apple-sftl-core`: `sftl_translate` hard-codes 4 logical pages per physical page
  (`address & 3`, `/ 4`) and lane = cau·2 + bus. It needs a new geometry entry: buses 2, caus 4,
  lanes 8, blocks 2048, pages 256, disk_pages 7812500. Subblocks, VFL bank location, bootstrap
  blocks, hidden-tail size and map batch can only come from raw NAND reads (the VFL headers) on a
  RAM-booted Linux.

## 2026-12-02: J2A boot chain and device tree (prepared on the Mac, iPad untouched)

**Boot chain:** `tools/build-bootchain.sh <j1|j2a>`, a macOS port of cascadia-j1-boot's
`build-bootchain.sh` (stephencox @d13af18). It uses iBoot32Patcher @77ab155 built with clang, the kit's
`ibss-sites.py` and `patch-ibec-rawgo.py`, and Cascadia's `img3pack.py`. The raw-go patch bytes
are hard-coded (`4ff00040 0690 1be0`) because there is no arm-none-eabi toolchain; capstone still
verifies them.
- **Pipeline check:** a J1 build matches all six hashes in the kit's SHA256SUMS (decrypted, patched,
  rawgo, and the plain IMG3).
- **J2A** (`boot/j2a/`, hashes in `boot/j2a/SHA256SUMS`):
  - `iBSS.j2a.patched`: what kloader starts. It is verify_shsh-patched at 0x66fe, and the USB wait
    for iBEC at 0x9fe00000 is kept.
  - `iBEC.j2a.rawgo.plain.dfu`: the plaintext IMG3 that iBSS takes over USB. It is
    verify_shsh-patched at 0x1a08c. `go` enters a raw ARM image at 0x80000000 (file 0x119e), and
    the jump helper's teardown at 0x1d8b0 is NOPed.
- **J2A vs J1:** the code at every patch site is byte-identical. The iBSS deltas are identical.
  The iBEC deltas are identical apart from the boot-args string, which sits 1 byte later in J2A
  (0x3fca8 vs 0x3fca7); it gets the same text.

**Device tree:** `dts/s5l8945x-j2a.dts` is OrchardLinux/linux armv7 @3069923's `s5l8945x-j1.dts`
with a new compatible (`apple,j2aap`), model and header. The modem stays unclaimed.
- No kernel code matches `apple,j1ap`: the machine matches `apple,s5l8940x/8942x`, and `j1fb` is an
  earlycon chosen by name.
- Built with dtc (alpine:3.20 in Docker): `dts/s5l8945x-j2a.dtb`.

**Still needed for the first RAM boot** (copy the J1 kit exactly; only the DTB and board files change):
1. Loader `loader/j1_boot.S`: the arm-none-eabi toolchain from the kit's Docker image.
2. Kernel: GCC 11.4 (Ubuntu 22.04 container) with the kit's `config/j1ap.config`. The kit's
   decompressor hooks only hold for that compiler, and `build-staging.sh` checks the hook words.
   The J2A DTB is appended.
3. Initramfs: the kit's userland plus files from this iPad's iOS: `*.mtprops`, the Wi-Fi
   `.trx`/`.txt` (J2A names to be checked) and the touch calibration.
4. Boot from the Mac: kloader (the kit pins Legacy-iOS-Kit's armv7 build by hash), then
   irecovery: iBSS in kDFU → iBEC → `setenv loadaddr 0x80000000` → staging → `go`. The iPad must be
   on the charger, and it needs a re-jailbreak afterwards.

## 2026-12-02: first RAM boot built (ran 11:04, see below)

Working tree: `kit/`, a copy of cascadia-j1-boot @d13af18 (GPL-2.0) with J2A scripts added.
- **Toolchain:** `docker build -t j1-kit-build kit/docker` (Ubuntu 22.04, arm-linux-gnueabihf-gcc 11.4.0).
- **Loader:** `kit/build/j1-boot.bin` matches the kit's SHA256SUMS. It is board-agnostic; FB_BASE
  0xbdb00000 is the same as in the J2A DTS.
- **Board files** (`ios-files/`, read from this iPad):
  - J2a.mtprops, mike.trx and mike.txt are byte-identical to the kit's J1 files.
  - mtcal.bin (1024 bytes) is the IODeviceTree multi-touch-calibration, equal to
    AppleMultitouchZ2SPI's "Calibration Data". It was read with `probe/rawprop.c`, not Cascadia's
    prebuilt mtcal.
  - wlan-mac.bin is the wlan node's local-mac-address.
- **Initramfs:** `kit/scripts/build-initramfs-j2a.sh` follows the kit's steps. The hostname is j2a.
- **Kernel:** `kit/scripts/build-kernel-j2a.sh` builds OrchardLinux/linux armv7 @30699238 in the
  Docker volume `orchard-linux-armv7` (macOS is case-insensitive). It uses multi_v7_defconfig with
  the kit's j1ap.config merged on top; every fragment symbol exists in the tree.
  `# CONFIG_MTD is not set`, so this kernel cannot touch the NAND. It embeds the initramfs and
  appends the J2A DTB. The kit's `build-staging.sh` passes: all 19 decompressor hook words match,
  the DTB is the appended tail, and the bootargs carry rdinit=/init. Hashes are in
  `kit/build/j2a-SHA256SUMS`.
  - `j2a-staging.bin`: both cores, Orchard's DTS bootargs.
  - `j2a-staging-1cpu.bin`: the same kernel with `maxcpus=1` added (dts/s5l8945x-j2a-1cpu.dts), as
    the kit ran the J1.
- **Boot:** `kit/scripts/boot-j2a.sh`, a macOS port of the kit's boot.sh. It runs kloader over
  `ssh ipad3` (kloader is pinned by hash), and irecovery only acts on CPID 0x8945 / BDID 0x04. It
  checks every hash before sending, and detects the Linux gadget 0525:a4aa with ioreg. The shell is
  `screen /dev/cu.usbmodem* 115200`.

## 2026-12-02 11:04: first RAM boot: Linux runs on the iPad3,3
`scripts/boot-j2a.sh` with the 2-CPU `build/j2a-staging.bin`. Wi-Fi mDNS was down, so ssh went over USB:
`iproxy 2222 22` and `IPAD3_SSH_OPTS="-o HostName=127.0.0.1 -o Port=2222 -o HostKeyAlias=<your-ipad-hostname>.local"`.
Timeline: kloader 11:03:32, button tap, DFU, iBEC 11:03:50, staging + `go` 11:03:58, gadget 0525:a4aa at 11:04:01.
Shell: `tools/ser.py /dev/cu.usbmodem1203 'cmd' ...` (non-interactive) or `screen /dev/cu.usbmodem1203 115200`.

| Area | Result |
|---|---|
| Kernel | `Linux j2a 6.12.0 #1 SMP` (Orchard armv7 @30699238), model "Apple iPad (iPad3,3)" |
| CPU | both Cortex-A9 cores online (`0-1`), 1.0 GHz by the watchdog calibration; no maxcpus=1 needed |
| RAM | MemTotal 974448 kB |
| Timer/IRQ | AIC1 timer PASS, IPIs live, LATE-SMOKE PASS |
| Display | simplefb fb0 2048x1536x32, fbcon rotated; WLED backlight 1669/2047 |
| Touch | `S5L8940X Capacitive TouchScreen` input0; Z2 firmware (J1.mtprops = J2a.mtprops) uploaded over SPI, IRQ firing |
| Wi-Fi | BCM4330 over USB (0a5c:bd19, "P=J2 p=3.1"), firmware 5.102.30.56 loaded, wlan0 MAC 4c:b1:99:xx:xx:xx |
| USB gadget | dwc2 g_cdc: ACM shell + ECM usb0 |
| Charging | `/var/log/charge.log`: PMU 0x3e 02 -> 4a (1000 mA input limit) |
| Storage | MTD off: no /proc/mtd, only ram/loop block devices; NAND untouched |
| dmesg | only regulatory.db missing (harmless) |

Fixes made during the run: `boot-j2a.sh` printed an empty port (glob without `(N)`); now waits for `/dev/cu.usbmodem*`.
Return to iOS: hold power + home, then re-jailbreak.

### Touch check and fix (2026-12-02 11:06–11:13)
Recorded /dev/input/event0 while the user touched top-left, bottom-right, middle, then dragged left to right.
Results: (28,3947) (3958,0) (2051,2136), and x 81->4022 at y~2045 (72 samples). X runs left to right, but Y is
inverted (0 at the bottom). `apple-z2.c` honours `touchscreen-inverted-y`. P105's DTS sets it; Orchard's J1 DTS does not
(J1 probably has the same bug). Added it to both J2A DTS files; new DTBs: j2a 3c00fa3c…, 1cpu 51ad08c4….
Rebuilt `kit/build/j2a-staging.bin` = 7131582b… (zImage 1e2fee3c…: same tree and config, rebuilt with a new build stamp).
The image that booted is kept as `kit/build/j2a-staging.boot1-good.bin` (a1507178…), with sums in `kit/build/j2a-SHA256SUMS.boot1`.
`j2a-staging-1cpu.bin` is stale (old DTB) and no longer needed, since 2 CPUs boot.

## 2026-12-02 11:22: read-only NAND probe kernel built (not yet run)
`VARIANT=nandprobe kit/scripts/build-kernel-j2a.sh` -> `kit/build/j2a-nandprobe-staging.bin` (bebb2593…, sums in
`kit/build/j2a-nandprobe-SHA256SUMS`). Boot it with `STAGING=build/j2a-nandprobe-staging.bin scripts/boot-j2a.sh`.
- Driver `kit/src/apple-h2fmi-ro.c` (copied into the tree as drivers/misc, CONFIG_APPLE_H2FMI_RO, default n). It is cut
  down from Orchard's mtd-apple-h2fmi.c to read sequences, takes any CE in the ADT's ce-bitmap (0x303) and any page length,
  and is a misc device `/dev/h2fmi-ro`. Probe touches no registers. Commands: gates, gates-on, regs, params B C,
  feature B C F LEN, read B C ROW LEN, sdr-bringup (refused while iBoot's DDR is live).
- It cannot program or erase: the compiled `ro_ops` table (20 bytes of .rodata) is 9297 777d 7700 7a00 0a37 eee7 9000 ff00
  ef00 e700. EF is accepted only inside the power-state setter (feature 0x180 = 2, volatile), and there is no data-in path.
  The build also fails if write-side opcodes appear in the source or if CONFIG_MTD is on.
- DTS `dts/s5l8945x-j2a-nandprobe.dts` (8dff53a4…): flash-controller0 windows as the ADT (same as P105), plus PMGR PS
  0x3f1010e0..ec (FMI0, FMI0-BCH, FMI1, FMI1-BCH: ADT device-clocks entries 59-62 carry PS indices 0x38-0x3b; the same
  rule gives SPI1 0xf101104 and USB1-REG 0xf1010b4, both verified on this board).
- Host side: `tools/nandro.py PORT OUTDIR 'gates' 'regs' 'params 0 0' ...` saves binary answers.
- First-session plan: gates -> regs (DDR inherited or not) -> params for (0,0) (0,1) (1,0) (1,1) -> firmware feature 0x9080
  -> bad-block feature 0x84|cau<<8 -> SLC page 0 of the top blocks (VFL bootstrap candidates, 2046/2047 by analogy with
  the 16 GB layout's 1062/1063).

## 2026-12-02 11:54–12:00: NAND probe session 1 (read-only), results
Boot: `STAGING=build/j2a-nandprobe-staging.bin scripts/boot-j2a.sh`, Linux up 11:54:27. Raw data in `nand/session1/`.

| Step | Result |
|---|---|
| Clock gates | FMI0, FMI0-BCH, FMI1, FMI1-BCH all on (ps 0x2ff), left on by iBoot |
| Controller state | **SDR, not DDR**: FMC_ON 1 and IF_CTRL 0x31111 on both buses after iBEC |
| `sdr-bringup` | Reset, ID, power state async on all 4 packages; ID `50 50 4e 01 00 06` ("PPN" 1.6); then IF_CTRL 0x23210 (P105 timing) works |
| Parameters | Identical on all 4: 2 CAUs per package, cau_bits 3, 2048 blocks (bits 11), 256 pages (bits 8), 128 SLC pages, raw 8224 |
| Firmware | `020076P` on all 4 |
| Bad-block feature (0x84 / 0x184) | Same on all 4: blocks 2040-2045 clear in both CAUs, plus block 7 in CAU 1. The same on every package means reserved, not worn out (the VFL lives in 2040-2041) |
| Page reads | 0x40 with structured FTL metadata on data blocks; 0x45 at SLC page 0 of 2042-2047 (nonmembers, as Orchard's SFTL notes); 0x49 on erased pages. No timeouts. |

**Addressing.** Row = page | block << 8 | cau << 19; the SLC view sets bit 22. An SDR page read sends the byte count 8224 and the row.
**Lanes.** The striping counters in block 1 page 0 (0x7078 … 0x7086, step 2) give lane = bus + 2·(2·CE + CAU):
lane 0 (b0 c0 u0), 1 (b1 c0 u0), 2 (b0 c0 u1), 3 (b1 c0 u1), 4 (b0 c1 u0), 5 (b1 c1 u0), 6 (b0 c1 u1), 7 (b1 c1 u1).
**VFL.**
- The bootstrap is SLC page 0 of **block 2041** on all 8 lanes: status 0x40, OOB starts `20ffff00`, and the member table at +0x100 is block 2041 on lanes 0-7.
- Group 0 (lanes 0-3) has all 128 SLC pages written; group 1 (lanes 4-7) has 36 and the rest erased.
- Header pages have tag 0xff; content tags 00-07. OOB bytes 4-7 count down per page (ffffffff → ffffff80).
- Header +0x0e = 0x07f0 (2032, the superblock count); +0x0c went from 2032 to 0x01a6 (422) in later headers.
- Block 2040 holds type-0x30 pages (`0700 f807 0000 f807 …` / `ffff dfff`), fully written on lanes 6-7 and partly on 4-5.
- Full SLC dumps of blocks 2040 and 2041 from all 8 lanes: `nand/session1/vfl-area/lane*/blk*/` (2048 pages, ~16 MiB raw).

**Candidate 32 GB SFTL geometry** (to confirm by parsing the dumps):
- buses 2, caus 4, lanes 8, blocks 2048, pages 256, subblocks 2032, vfl_pages 128, vfl_first 2040 (?), bootstrap {2041}, disk_pages 7812500.
- Still unknown: map_batch, lpages (hidden tail) and the summary/sequence flags, which come from the FTL context that the VFL content pages point to.

**Driver changes this implies:**
- h2fmi: 2 chunks of 4112 per page (8192 data + 32 OOB); CE per lane; cau = (lane>>1)&1, ce = lane>>2.
- The bus comes up in SDR from iBEC, so the SDR path (reset + power async + 0x23210) is the normal case here, not a fallback.

### Touch fix confirmed (probe kernel, 2026-12-02 ~12:10)
With `touchscreen-inverted-y`: top-left (94,156), bottom-right (3987,4096), middle (1941,2020), and a left->right drag
x 23->3938 at y ~1934->2075 (71 samples). Both axes now run from the top-left corner. Fixed.

## 2026-12-02 12:15: VFL parsed offline; read-only MTD driver built (not yet run)
**VFL parse** (`tools/sftl_vfl.py nand/session1/vfl-area`, output `nand/session1/vfl-parse.txt`). Every check in Orchard's
`sftl_vfl()` passes on the dumps:
- 4 identical copies per page in both groups; unbroken age chains.
- Group 0: 128 pages (62 headers). Group 1: 36 pages (17 headers).
- Checkpoint: group 1 page 35, age 0xffffff5c. Header +10 = 16, +12 = +14 = **2032**; members at +0x100 = block 2041 on lanes 0-7.
- Lane tables at g1 p16..p30: every lane leaves out block 0 and blocks 2032-2047; lanes 0-2 also leave out 2031. There are no flag values.
So the 32 GB entry is: subblocks 2032, vfl_pages 128, bootstrap {2041}, VFL members ≥ 2032 (vfl_first 2032 holds, though 2040/2041 are the only
used ones). A few older group-0 headers have +12 = 0x01a6 (422); the checkpoint does not.

**Driver: why not Orchard's h2fmi.** It bakes 16 KiB pages into its header, KUnit tests and write paths, and changing it in place
risks P105. The FTL (apple-sftl-core.c) assumes 4 KiB chunks × 4 per page in its address math (`& 3`, `/ 4`, `pages * 4`), its
footer/summary checks (`chunks % 4`) and its buffers (APPLE_PPN_PAGE_SIZE). Some of those 4s may be iOS format facts, so the
FTL port waits for real context data.

**`VARIANT=nandmtd`** → `kit/build/j2a-nandmtd-staging.bin` (5012930d…, DTS `dts/s5l8945x-j2a-nandmtd.dts` with
`orchard,register-mtd`). The same `apple-h2fmi-ro` driver also:
- brings the bus up at probe, checks every package against the measured geometry (refuses anything else), and registers 16
  read-only MTDs: `j2a-lane0..7` (normal, 256 pages per block) and `j2a-lane0..7-slc` (128), 8192 + 32 OOB per page. No write or
  erase method and no MTD_WRITEABLE, so the MTD core returns -EROFS for every write. Orchard's h2fmi/SFTL, UBI and mtdblock stay
  off (the build checks this). The compiled ro_ops table is unchanged; there are no write/erase/program symbols.
- stream mode: `echo "stream LANE SLC FIRST N" > /dev/h2fmi-ro; cat /dev/h2fmi-ro` gives N records of
  [status, ret, lane, slc] + 8224 raw (data + OOB).
- Host: `tools/nandstream.py PORT OUT heads|pages|rows`. It pipes the stream through busybox `nc` over the USB ECM link
  (device 169.254.77.2). The Mac binds to the gadget interface found by its MAC 02:10:5a:31:00:01 (IP_BOUND_IF).
  `tools/nandrec.py` splits the records.

**Session 2 plan:**
1. `heads`: page 0 of every superblock 1-2031 (first member lane), ~17 MB. The OOB kind (0x1f / 1 / 2) classifies each block,
   as `apple_sftl_load` does.
2. Offline: find the context blocks and the open/closed user blocks from the heads.
3. Stream those superblocks and the footers; then port SFTL's chunks-per-page and buffers to 8 KiB, add a writer=false 32 GB
   geometry, and test the mount against the dumps before booting it.

## 2026-12-02 12:51–13:10: session 2 (read-only MTD kernel) and the FTL port. iOS's disk now reads through Linux code.
Boot: `STAGING=build/j2a-nandmtd-staging.bin scripts/boot-j2a.sh`.
- **Probe and MTDs:** all 4 packages pass the geometry check at probe; 16 read-only MTDs registered. `/dev/mtd8` (lane 0 SLC) block 2041
  page 0 is byte-identical to the session-1 dump.
- **Streaming:** USB ECM (Mac en8, 169.254/16 self-assigned): 1.2 MB/s for per-page commands, ~5.9 MB/s for contiguous ones.
- **Dumped (nand/session2, 460 MB total with session 1):**
  - heads (page 0 of every superblock);
  - tails (pages 254-255 of every lane of every superblock);
  - full superblocks 978 and 330 (context), 218/1043/1476/1689/1993 (kind 0x02), and the open blocks 35/161/606;
  - 7 single pages the mount asked for (`fetch-*.rows`).

**What the media holds** (heads): 2005 user blocks (kind 0x01), 5 kind-0x02 blocks, 1 context (0x1f: block 978), 20 erased.
- **Context block 978:** 82 chunks: base 2, stats 2, block table 4, user seq 8, read counts 2, map 64 (54 range records + 10
  terminators). Orchard's native layout rounds each section to whole pages; at 2 chunks per page it predicts exactly this.
- **Map:** lpages = 7812516 (7812500 + 16 hidden); map batch 64. The base names blocks 978 and 330. 330 is the previous context,
  already reused for newer user data (an iOS behaviour Orchard's loader rejected). Block 934 (role CONTEXT in the table) is reused too.
- **Footers** on 8 KiB pages use 2/4/6/8/10 chunks (multiples of 2, not 4), with `meta[1]>>1 == chunks`, the 0xffff tail and
  span + chunks = 4096.

**FTL port** (`sftl-port/`, patch `kit/patches-sftl-8k.diff`, 140+/88-):
- The core, account and apple-ppn.h changes make chunks per page a runtime value (`lpp`) and size every page/OOB compare from the
  geometry. The provider gains page_size/oob_size (0 = the old 16 KiB).
- Native context tags use lpp-sized sections. A named context block that already holds user data is skipped (`reused_names`).
- The read-only 32 GB geometry entry: subblocks 2032, vfl_pages 128, vfl_first 2032, bootstrap {2041}, map_batch 64,
  disk 7812500, lpages 7812516, hidden_tail_type2, degrade_remnants, lpp 2, **writer false**. On top of that, apple_sftl_write and
  VFL rotation refuse lpp != 4 (-EROFS / -EOPNOTSUPP); the writer code itself is untouched.
- **Harness:** `sftl-port/build.sh` → `harness store.idx [lpages]`. It compiles Orchard's unmodified-layout C with clang against
  `sftl-port/shim` and serves pages from the dumps (`tools/storeidx.py nand > sftl-port/store.idx`). A missing page goes to
  missing.rows and is fetched with `nandstream.py rows`.

**Result:** `apple_sftl_load` = 0 (read-only): 13419 page reads, 26519 map runs, checkpoint 0x18aa521a, journal/sequence 0x18ab4094.
- **lpage 0 is byte-identical to `device/lwvm-lba0.bin`** (the LwVM header iOS read from /dev/rdisk0): sha256 23f10beb….
- lpage 8192 (System, LwVM chunk 1) holds an HFSX header: v5, 4 KiB × 626275 blocks = 2.39 GiB, 0.17 GiB free.
- lpage 638976 (Data, chunk 78) is ciphertext: iOS encrypts the Data partition with the EMF key in the FMI AES path
  (ADT use-4k-aes-chain = 1). Linux will not read iOS's /var, and the shrink must happen from iOS (as in the P105 recipe).

## 2026-12-02 13:30: read-only disk kernel built (not yet run)
`VARIANT=nandsftl kit/scripts/build-kernel-j2a.sh` → `kit/build/j2a-nandsftl-staging.bin` (520829c5…, DTS `dts/s5l8945x-j2a-nandsftl.dts`
with `orchard,register-mtd` + `orchard,register-sftl`).
- Contents: the nandmtd kernel, plus Orchard's SFTL with the 8 KiB port copied into the tree (verified: the tree's files have the same
  sha256 as `sftl-port/src`), and Orchard's block frontend, LwVM partition parser and HFS+.
- `apple-h2fmi-ro` registers an "apple-sftl" provider with **read_page only**. Orchard's block driver makes a disk writable only with
  program_page and a non-read-only map, so this disk is read-only twice over (and the 32 GB geometry has writer false).
  Orchard's h2fmi stays off.
- Expected on the device: `applesftl0` (7812500 × 4 KiB) and LwVM partitions p1 (System) and p2 (Data). Check
  `mount -t hfsplus -o ro /dev/applesftl0p1 /mnt` and System/Library/CoreServices/SystemVersion.plist (9.3.6 / 13G37). Data is
  EMF ciphertext and will not mount.

## 2026-12-02 15:12: iOS's own filesystem read through Linux (read-only disk kernel)
Boot: `STAGING=build/j2a-nandsftl-staging.bin scripts/boot-j2a.sh`.
- The probe registered 16 MTDs and the read_page-only provider at 1.24 s.
- **The SFTL loaded at 12.05 s** (read-only, "incomplete metadata publication": the 32 GB geometry has writer false) with
  7812500 logical pages at sequence 413922062 (0x18ab4a0e). That is newer than the dumps, so this was a live replay of the
  current media.
- LwVM: `applesftl0: LwVM: p1 p2`. applesftl0 31250000 KiB, **p1 2505100 KiB (System), p2 28460660 KiB (Data)**.
  sysfs ro = 1 on the disk and both partitions.
- `mount -t hfsplus -o ro /dev/applesftl0p1 /mnt/sys`: SystemVersion.plist says **iPhone OS 9.3.6, build 13G37**; 85 apps in
  /Applications; df shows 2.4G with 179.2M free.
- The hfsplus "not cleanly unmounted" warning is expected: iOS's root was live when kloader ran. The mount was read-only anyway.
- p2 (Data) reads as EMF ciphertext, as predicted.

## 2026-12-02 15:43–15:50: 8 GiB Linux partition made from iOS
See ios-tools/PARTITION.md. In short:
- `hfs_resize` shrank /private/var to 20,553,781,248 bytes; then gptfdisk recreated Data (626281-5644293, original GUID and attributes)
  and added `Linux` 5644294-7741445 (8 GiB).
- The LwVM kext rewrote the on-flash header at once: Data chunks 78-690, Linux chunks 691-946, both contiguous and in order.
  `/dev/disk0s1s3` exists.
- The emulated GPT disk ends at Data's old end (7741445), not at the media size, so the plan moved down by 52,835 sectors.

**Restart checked (2026-12-02 15:59:38 boot):** iOS booted normally and the user re-jailbroke it. /private/var is mounted (20,072,052 KiB, 12.3 GB free; iOS Settings shows about 11 GB available), `/dev/rdisk0s1s3` is present, and both LwVM header copies are byte-identical to the 15:50 write (ios-tools/after-reboot).

## 2026-12-02 16:35: Omarchy root image, startup step and omarchy kernel built (not yet written or booted)
- **Root.** omarchy-a's armv7h base (`ref/omarchy-a/out/components/base/d6afe6dcd852eed5`, rootfs.tar.gz 1.04 GB, a020de42…), built by
  its `tools/build.py` under QEMU through `kit/podman-shim` (hand route, not `orchard build`), then `release/public_root.build`
  (release j2a-dev-20261202: 2.47 GB, 85,214 entries; serial-getty@ttyGS0, orchard-usb-network, orchard-ssh enabled).
- **Image.** `kit/omarchy-build/make-root-image.sh`: Orchard's boot/root-image mke2fs.conf (4 KiB, inode 256, metadata_csum,
  64bit, flex_bg, orphan_file; -m 0 -L root, initialised inode tables and journal), sized to the partition:
  - **2,097,152 blocks (8 GiB)**, 711,977 used (2.72 GiB) in 7 ranges (`omarchy-j2a-root.map.json`); e2fsck -fn clean;
  - sha256 **d1b975dc…** (the full 8 GiB). The image lives in the Docker volume `omarchy-j2a-stage` (/root.img), because
    Docker Desktop's file sharing cannot hold it sparse;
  - J2A additions (local only): brcmfmac4330.bin; `j2a-touch.service` (kit z2-boot-j1 + J1.mtprops + the unit's mtcal,
    Restart=always); root autologin on ttyGS0; /etc/orchard/j2a-image.json.
- **Startup.** `kit/initramfs-j2a/init` is the initramfs /init.
  - Without `j2a.root=` it is the kit's busybox init.
  - With it: rcS, charge-up, wait up to 120 s for the device, ext4 ro,noload + tmpfs 40% + overlay, move /dev /proc /sys,
    then switch_root to /usr/lib/systemd/systemd. The halves are kept at /mnt/j2a-ro and /mnt/j2a-rw.
  - Any failure falls back to the kit's shell on ttyGS0. rcS is guarded so it runs once.
- **Kernel.** `VARIANT=omarchy` → `kit/build/j2a-omarchy-staging.bin` (5eb73fb4…): the nandsftl stack, plus DRM + simpledrm
  + fbdev emulation (FB_SIMPLE hidden; apple-sgx is the mini's MP2, not this MP4), MEMCG, BPF, cgroup BPF, user/net
  namespaces, FUSE, ZRAM, and `CONFIG_CMDLINE="j2a.root=/dev/applesftl0p3"` with CMDLINE_EXTEND.
- **Writer.** `kit/omarchy-build/write-root.sh check|write|verify` streams the 7 ranges from the volume to iOS's
  `dd ibs=65536 obs=1048576 seek=… of=/dev/rdisk0s1s3`, then reads them back on the iPad with openssl.
  - `check` (read-only) passed: partition 3 'Linux', 5644294-7741445, 2097152 sectors, not mounted.
  - Range hashes: 2594a370…, 2fc02106…, 8cadc85a…, bcdc83cc…, 8f83fcb8…, c505c8fc…, d1681e74….

## 2026-12-02 16:42–17:05: root written; first Omarchy boot attempt
- **Write.** `write-root.sh write` wrote all 7 ranges at 7.2 MB/s (range 0: 2,769,182,720 bytes in 382 s). `verify` (after
  fixing the read-back loop: ssh -n, or ssh eats the range list) compared **all 7 ranges on /dev/rdisk0s1s3 equal to the
  image**.
- **Boot.** `STAGING=build/j2a-omarchy-staging.bin` booted at 16:54:12 and the gadget was up at 16:54:27.
  - `simpledrm` initialised: `[drm] Initialized simpledrm 1.0.0 for bdb00000.framebuffer`, `fb0: simpledrmdrmfb`.
  - j2a.root reached /init (CMDLINE_EXTEND works).
  - **But `apple-sftl … probe … failed with error -74` (EBADMSG) at 9.9 s**: no applesftl0, so /init waited 120 s and fell
    back to the kit's shell as designed.
  - The shell answered once: uptime 2 min, the dmesg above. Later the Mac's `open()` of the ACM port blocked with no holder
    on the Mac, so the device side appears hung.
- **Likely cause of the EBADMSG.** The media changed since the validated dumps: two clean iOS shutdowns (new checkpoints)
  and the 2.8 GB write. This needs a fresh dump of heads, tails and context through the read-only MTD kernel, then the
  harness with the EBADMSG trace.
- **The photo of the panel** (`logs2.jpeg`, user's) shows Linux was not hung. The SFTL ran during driver init for about 9 s (the
  gadget came up at 9.9 s instead of 0.9 s), /init waited from 10.7 s and fell back at 131.4 s, and the kit's touch bootload
  ran. At 524.7 s `dwc2 … dwc2_hsotg_ep_sethalt(ep0, 1)`: the gadget stalled EP0 on a request from the Mac's repeated
  port opens, which is why macOS blocked in open(). A cable replug would have cleared it; the user restarted iOS instead.
- **Prepared for the diagnosis:** `VARIANT=sftltrace` → `kit/build/j2a-sftltrace-staging.bin` (75d9ea44…). It is nandsftl
  with all 92 -EBADMSG sites of apple-sftl-core.c logging `apple-sftl: EBADMSG at core.c:N (func)`. The edit is applied in the
  build container for that build only and restored by a trap; the volume tree stays clean. Next boot: read dmesg, then dump
  heads/tails/context over ECM for the harness. Serial: one long-lived session, no repeated opens (EP0 stall).

## 2026-12-02 17:30–18:10: why the SFTL rejected the media, and the fix
- **Trace boot.** `j2a-sftltrace-staging.bin`: the real rejection is `EBADMSG at core.c:1158 (sftl_check_context_remnant)`,
  which is line 1157 of the committed file, `if (sequence >= selected) return -EBADMSG;`.
- **Session 3 dumps** (nand/session3, fresh only, indexed by `tools/storeidx3.py`):
  - heads: 286 changed since session 2; the context moved 978 → **625** (sequence 0x18bc62de…0x18bc632f, 82 chunks,
    names {625, 733}, map complete at 7812516);
  - 733 is the erased reserved site;
  - VFL SLC 2040/2041, tails, the open blocks 475/761/1747, and 66 fetched pages.
- **The cause.** Block **1747** has role CONTEXT in the new block table but now holds journal data written after the
  checkpoint: kind 1, **flag 1** (GC move), sequence 0x18bc7362, user epoch 0x15ec. sftl_user_epoch_valid allowed an older
  epoch only for flag 0 (relocation), so sftl_journal_meta refused the page and the remnant check rejected the medium.
- **Fix.** Linux fork `f3f5ab072`, `mtd: apple-sftl: Accept moved data's user epoch on the 32 GB layout`:
  geometry flag `moved_epochs` (sftl_32gb only); kind 1 flag 1 key < lpages → epoch ≤ sequence >> 16.
- **Result (harness, fresh data).** Mount OK: 15,464 page reads, 26,896 runs, checkpoint 0x18bc632f, journal 0x18bd23cb.
  - lpage 0 == the current 3-partition LwVM header.
  - **LwVM partition 3 = physical chunks 691-946, so its block k is SFTL lpage 691*8192 + k** (not GPT sector 5644294 +
    k). Its blocks 0-3 and 676069 equal the image (ext4 magic 53ef at 0x438).
- Rebuilt `kit/build/j2a-omarchy-staging.bin` (b86602f3…) from the branch with the fix.

## 2026-12-02 17:57: Omarchy A runs from the iPad3,3's own flash
`STAGING=build/j2a-omarchy-staging.bin` (with the moved-epoch fix):
- SFTL loaded the live media at 15.3 s, read-only: sequence 415092769, `applesftl0: LwVM: p1 p2 p3` (p3 contiguous,
  registered directly).
- /init found `/dev/applesftl0p3` at once; EXT4 ro (no journal replay), tmpfs overlay, then switch_root to systemd.
- Serial: `Omarchy 6.12.0 (ttyGS0)`, `omarchy-ipad login: root (automatic login)`.
- Running: greetd, labwc, quickshell (`qs … shell.qml`), omarchy-keyboard, wvkbd, omarchy-powerd, j2a-touch.
  Memory 234 MB used of 948; zram swap 1.9 GB.
- The panel: boot log, black for about 2 min (software start-up and omarchy-pacman-init populating the keyring), then
  the Omarchy home screen.
- **Orientation.** wlroots drove the output landscape (2048x1536, transform normal, scale 2) while touch is portrait.
  `wlr-randr --output Unknown-1 --transform 90` was upside down; **`--transform 270` is upright (home button at the
  bottom) and touch lands where tapped**: the user opened the app drawer (Files, Firefox, Foot, Omacalc, Omactivity,
  Settings).
  - Applied live only. To persist it, the J2A image needs a labwc autostart `wlr-randr --transform 270`; Omarchy has no
    orientation data for this board.
- **Very slow.** No GPU: simpledrm + wlroots pixman at 1536x2048x32 on the 1 GHz A9s, and quickshell rasterising in
  software. At idle `qs` uses about 8 % and labwc about 4 % CPU.
- **Failed units.** `orchard-ssh` (no /usr/bin/dropbear) and `orchard-usb-network`: usb0 got 172.16.42.1/30, then the
  unit failed on its busybox DHCP. public_root adds Orchard's static dropbear/busybox only with Orchard's tools bundle.
  Audio and Wi-Fi are not set up (muted; no network).

## 2026-12-02 18:30: why the desktop is slow, and kernel-side rotation
**Measured on the running desktop** (serial, one session):
- vmstat: no I/O wait, no swapping, about 40 % user + 20 % system.
- **labwc** used 80 % of a core even idle; `qs` 3-8 %. The display committed only about 2-3 frames/s (framebuffer
  changes in 50 samples over 5 s), so each frame cost about 200 ms of near-full-screen software compositing.
- **A/B on the same content:** labwc **72 %** with `transform 270`, **31 %** unrotated (pixman has no fast path for a
  turned composite). On the idle home screen it was still 51 % with about 2.6 frames/s: something on screen keeps
  damaging (not the rotate or brightness daemons, which exit without sensors).

**Fix 1: rotate in the kernel.** Linux fork:
- `f0019837b` `drm/tiny: simpledrm: Turn a rotated scanout in the copy`: an opt-in DT `rotation` (0/90/270). simpledrm
  presents the upright mode, and every column of a damage rectangle becomes one scanout-row run, built in a row buffer
  and written with `iosys_map_memcpy_to`. Native format only; no panic screen when rotated. checkpatch clean, W=1 clean.
- `bbd3f30f4` `ARM: dts: apple: j1: Turn the framebuffer for simpledrm` (`rotation = <270>` on the iPad 3 framebuffer).
- The omarchy variant's CONFIG_CMDLINE is now `j2a.root=/dev/applesftl0p3 fbcon=rotate:0` (fbcon must not turn it again).
- Built `kit/build/j2a-omarchy-staging.bin` (4e7bea64…). Not yet booted. Expect a 1536x2048 output with transform normal
  and touch matching without wlr-randr.

**Still open:** the idle damage source (try `WLR_SCENE_DEBUG_DAMAGE=highlight`) and why small damage costs about a full
frame.

## 2026-12-02 19:00: speed fixes before the next boot
**Measured on the kernel-rotation boot** (`rotation = <270>`, untiled):
- Output 1536x2048, transform normal. **labwc 0 % idle, 1 framebuffer change in 50 samples** (it was 51-72 % and 13 with
  wlroots rotating).
- But the picture was upside down, and the untiled turned copy visibly swept the screen; `transform 180` was applied live
  for the user.
- systemd-analyze: **userspace 5 min 15 s**; `omarchy-pacman-init` 4 min 12.8 s, ldconfig 21.4 s,
  dev-applesftl0p3 17.5 s, udev-trigger 15.9 s, NetworkManager 14.5 s. qs already runs `QT_QUICK_BACKEND=software`.

**Fixes (Linux fork, normal pushes on top; a force-push to rewrite was refused):**
- `89eb75856` `drm/tiny: simpledrm: Copy a turned scanout in tiles` (32x32: a tile reads short runs of 32 rows).
- `5d6709422` `ARM: dts: apple: j1: Turn the framebuffer the way fbcon does`: **rotation = <90>**, i.e. upright (x, y)
  at scanout (2047 - y, x), as fbcon rotate:1. wlroots applies the inverse of an output transform, so its
  "transform 270" is this 90.
- `1eb9f2e64` `ARM: dts: apple: j1: Give simpledrm the framebuffer as memory`: reserved-memory `fb_mem`
  (0xbdb00000, 12 MiB, no-map) as the framebuffer's memory-region. Through "reg" alone simpledrm used I/O memory, and ARM's
  `_memcpy_toio` is a `writeb` loop (one byte per store, checked in arch/arm/kernel/io.c).
- Kernel `kit/build/j2a-omarchy-staging.bin` 11fc546e….
- Still to tidy: checkpatch flags 3 lines over 100 columns in the tile loop.

**Image** (`make-root-image.sh`, rebuilt):
- masks `omarchy-pacman-init` (the RAM overlay loses the keyring anyway);
- stamps /etc/.updated and /var/.updated with /usr's mtime (TIMESTAMP_NSEC), so ConditionNeedsUpdate units skip.
- New image sha256 **65799a8e…**, 711,979 blocks in the same 7 range starts. It must be rewritten from iOS
  (`write-root.sh write`) before booting it.

## 2026-12-02 19:17–19:45: tiled + memory-region boot, and why touch felt dead
Root rewritten from iOS (image 65799a8e…, all 7 ranges verified), kernel 11fc546e….
- **Upright** without wlr-randr; output 1536x2048, transform normal, scale 2. dmesg: `preferring "memory-region"`,
  `turned 90 degrees: presenting 1536x2048`. The boot log still sweeps, but faster.
- **Boot 1 min 16 s total, userspace 54 s** (was 5 min 35 s). The user saw the home screen about 1 min after the boot log
  (was 2 min+).
- **Touch reaches the kernel** (apple-z2 IRQ 341 → 983 → 1183 → 1690 across the session) and labwc handles it. The latency
  is in userspace:
  - **The shell animates on the CPU.** Commons/Style.qml `reduceMotion` ("off with Hyprland's own animations, as `omarchy
    toggle animations` turns them off for machines that render on the CPU") is read only from `hyprctl -j getoption
    animations:enabled`. Under labwc hyprctl is missing, so it stays false and every animation is rasterised in software at
    1536x2048. A few taps cost the shell about 15 s of CPU.
    **Live test** (RAM overlay only): reduceMotion true, shell restarted (environment copied from the old one, without
    OMARCHY_START_LOCKED). The user could then pull down the notification and control centres and use Settings: "a bit
    faster".
  - **The image picker** (`omarchy-picker-process`, the theme/background chooser):
    - it runs Qt Quick on llvmpipe (`env -u QT_QUICK_BACKEND … QSG_RHI_BACKEND=opengl`);
    - its readiness loop calls `qs ipc … picker ping` every 0.1–0.2 s while starting and while open. Each ping is a new Qt
      process at about 45 % CPU for 1 s or more, which starves the picker it waits for.
  - Smaller costs:
    - the brightness panel runs `python3 arch-ipad-auto-brightness status` about every 5 s while open;
    - the first input after idle starts `python3 omarchy-powerctl input`;
    - `hyprctl` and `omarchy-audio-output-sink` are missing and keep failing.
- **Stuck contact.** Dragging the brightness slider "froze" the control centre: EVIOCGKEY showed **BTN_TOUCH down with no
  finger on the glass**. apple-z2 had logged 11 `bad frame header ea 0X …` / `no frame after 4 tries` since 387 s, and a
  dropped lift-off report leaves the last contact down. The control centre then ignores every new touch. The digitizer IRQ
  line read high (not held), and later reports cleared it. Closed the control centre with
  `omarchy-shell omarchy.controlcenter close`.
- **Wi-Fi** scans (Settings lists nearby networks); not joined yet. **Bluetooth** has no kernel support or device
  (no /sys/class/bluetooth); the BCM4330's BT half is on a UART and needs hci_uart/BCM, a DT node, BT_REG_ON and a .hcd patch.
- No kernel panic at any point; the backlight (apple-pmu-wled, 0–2047) is writable by `tablet` (video group).

**Next boot** (build on the Mac first; write and boot only on the user's go):
1. apple-z2: release all contacts when a frame is bad or lost.
2. simpledrm: an opt-in half-resolution presentation (768x1024, pixels doubled in the copy). omarchy-panel-scale already maps
   768x1024 to scale 1, which means 4× fewer pixels for qs, labwc and the copy.
3. Image changes:
   - reduceMotion on;
   - the picker waits on its child's pid instead of spawning ping processes, and uses the software backend;
   - the brightness panel stops polling;
   - dropbear for SSH.

## 2026-12-02 20:00: next boot built (not yet written or booted)
- **Kernel** `kit/build/j2a-omarchy-staging.bin` (089347db…). The previous one is kept as
  `kit/build/j2a-omarchy-staging.tiled-good.bin` (11fc546e…). Linux fork:
  - `d576e3110` `Input: apple-z2: Lift contacts that a lost frame would have released`:
    - a good header longer than asked (the frame grew between the length and the read) re-asks for the length;
    - after a failed read, if no good frame comes within 200 ms, every contact is lifted;
    - INPUT_MT_DROP_UNUSED, since every frame lists every touch.
  - `a511fc6b3` `drm/tiny: simpledrm: Optionally present a turned scanout at half size`: `simpledrm.zoom=2` presents
    768x1024, and the copy writes each pixel as a 2x2 block. The omarchy CONFIG_CMDLINE is now
    `j2a.root=/dev/applesftl0p3 fbcon=rotate:0 simpledrm.zoom=2`. omarchy-panel-scale maps 768x1024 to scale 1.
- **Image** sha256 **4a97fa1d…**, 711,979 blocks in the same 7 range starts (`.prev` map and hash kept):
  - Style.qml `reduceMotion: true`;
  - omarchy-picker-process waits for `$XDG_RUNTIME_DIR/quickshell/by-pid/$child/ipc.sock`, then pings at most every
    0.5 s (was a Qt ping every 0.1 s). It keeps llvmpipe: picker.qml says its MultiEffect masks need OpenGL;
  - omarchy-auto-brightness (`/bin/sh`) answers `status`/`available` itself when no `iio:device*` exists (was 3.5 s of
    Python CPU per call);
  - no dropbear yet: it needs Orchard's pinned source (dropbear-2026.94.tar.bz2), which is a download.
- Next: `write-root.sh write` from iOS, then boot. Both only on the user's go.

## 2026-12-03 10:00: measuring boot built (not yet written or booted)
**Kernel `VARIANT=omarchydbg`** → `kit/build/j2a-omarchydbg-staging.bin` (4c64c143…):
- Both omarchy kernels now use voluntary preemption and a 250 Hz tick; the kit's config had no preemption at 100 Hz.
  The plain one is `kit/build/j2a-omarchy-staging.bin` (8b89c389…); `j2a-omarchy-staging.tiled-good.bin` is kept.
- Debug config: IKCONFIG_PROC, PSI, SCHEDSTATS, TASKSTATS and TASK_DELAY_ACCT, DYNAMIC_DEBUG, event tracing with the
  wakeup tracer (no function tracer: it would cost every call), LOG_BUF_SHIFT 19.
- Command line adds `log_buf_len=4M printk.devkmsg=on initcall_debug apple_z2.dyndbg=+p trace_buf_size=4M
  trace_event=sched:sched_process_exec,sched:sched_process_exit,sched:sched_process_fork`, so every process spawn is in
  the trace buffer from boot.
- Linux fork: debugfs counters, a clock read or two per operation:
  - `ccf9eeb2b`: `dri/N/simpledrm_copy` (updates, rects, pixels, ns, max);
  - `96aa8bee4`: `apple-h2fmi-ro/` (reads, errors, read_ns, read_max_ns, lock_wait_ns);
  - `75f5d9468`: `apple-z2/` (irqs, frames, retries, grown, failed, lifted).

**Image** (J2A_DEBUG=1, sha256 **c3414e09…**, 711,986 blocks, the same 7 range starts), `kit/omarchy-build/j2a-debug/`:
- `j2a-debugd` (one Python process, Nice 10) samples every 3 s into /run/j2a-debug/samples.jsonl:
  - CPU split, context switches and forks;
  - PSI, memory, paging and interrupts;
  - the top 12 processes by CPU;
  - the kernel counters.

  It also logs every touch down and up with its evdev delivery lag (touch.log), and markers written to
  `/usr/lib/j2a/mark TEXT`.
- `j2a-usbnet`: usb0 169.254.77.2/16, and `socat` serving `/usr/lib/j2a/debug-bundle` (read-only tar.gz) on port 7777.
  The bundle holds:
  - dmesg, the journal, systemd-analyze (time, blame, critical chain, plot) and failed units;
  - ps and threads, /proc stats, the kernel config;
  - the trace buffer, the counters, initcalls sorted by time;
  - the user runtime logs and Quickshell's logs;
  - `~tablet/.cache` as a tar, so the next image can carry the QML caches built on the device.
- The shell runs with `QSG_RENDER_TIMING=1 QSG_INFO=1` and Qt's scene-graph timing and QML disk-cache log categories;
  labwc runs with `-d` into `$XDG_RUNTIME_DIR/labwc-debug.log`.
- Mac: `tools/pull-debug.sh [label]` fetches and unpacks into debug/<stamp>/ and runs `tools/debug-summary.py`.

**Run:** `write-root.sh write` from iOS, then `STAGING=build/j2a-omarchydbg-staging.bin scripts/boot-j2a.sh`. Both on
the user's go.

## 2026-12-03 11:25–11:50: measuring boot, session 1 (debug/20261203-114256-session1)
Boot of `j2a-omarchydbg-staging.bin` with image 2ead1ace… (debug + dropbear). 1 min 20 s (kernel 28.9 s incl.
initcall_debug, userspace 51.6 s). Half-size presentation visible (console about 2× larger, faster). SSH over the
cable works (`root@169.254.77.2`, bring-up key); socat's bundle port returned nothing, SSH pulls it (7.4 MB, 93 s).
- **CPU:** both cores over 80 % busy in 111 of 321 samples; PSI cpu some mean 33 %, max 98 %.
  - Long-lived processes used about 300 of the roughly 1,240 busy core-seconds: qs 178 s, j2a-debugd 45 s,
    systemd 41 s, labwc 25 s. Short-lived processes used the rest: 9,899 execs in 17.5 min.
  - **qs → omarchy-battery-status 2,701 times** (plugins/panels/power/Status.qml, Timer 1000 ms; 0.54 s per run;
    no power_supply on this board).
  - **Menu.qml's guard batch** (`bash -lc`, per menu/launcher reload) brings omarchy-toggle-enabled (294),
    omarchy-hw-x86 (147), omarchy-hyprland-toggle-enabled, a Dell XPS touchpad match, xdg-settings and jq.
  - The autostart's udiskie watcher ran 450 × `sleep 2`. First-login theme work ran again:
    vipsthumbnail 36 s, render-labwc-buttons.py 24 s.
  - (The sampler's kworker totals were wrong: it re-counted a kworker whenever its comm changed. threads.txt shows
    17 s or less each.)
- **Fine:**
  - touch: 2,464 frames, 1 failed read, 0 forced lifts. evdev delivery had a median of 15 ms, with seconds only
    when the CPU was saturated (the reader runs at nice 10);
  - simpledrm: 0.6 updates/s, nearly full-screen (710 kpx of 786 kpx) at 100 ms each, 5.8 % of a core;
  - NAND: 62 page reads/s at 0.8 ms;
  - no memory pressure, no swap.
- **Boot:** sftl_init 11.6 s (initcall); udev-trigger 17.2 s, dev-applesftl0p3 15.1 s, NetworkManager 11.5 s,
  udisks2 6.5 s, tmpfiles-clean 5.8 s.
- **App drawer:** long bottom swipes only opened the overview. labwc 0.20.2 (97f28877) has no threshold option. Retest
  after the storm fixes; if it still fails, read its overview/swipe code.
- **QML disk cache:** Quickshell loads most files as `qs:@/qs/...`, which Qt's disk cache refuses ("File has to be a
  local file"), so the shell recompiles them every start (about 47 s of CPU for a restart).

**Fixes, image b199014d… (built), tested live in RAM first** (no QML errors; battery-status down from about 78 to
2 runs per 30 s):
- Status.qml interval 60 s;
- Menu.qml keeps each guard script's answers for 60 s;
- autostart without the udiskie watcher; udisks2 and systemd-tmpfiles-clean.timer masked;
- home seed (home-seed/home.tgz, local): this session's ~tablet/.cache, .local/state (theme and migration markers)
  and .config, so a boot is no longer a first login;
- j2a-debugd samples every 5 s and tells processes apart by start time; pull-debug.sh uses SSH.

## 2026-12-03 12:28–13:10: measuring boot, session 2 (debug/*-session2), then buttons and gestures
Image b199014d… (storm fixes and home seed), `j2a-omarchydbg-staging.bin` 4c64c143…. Boot 1 min 25 s
(sftl_init 16.5 s this time).

| | session 1 | session 2 |
|---|---|---|
| idle CPU | 42 % | **58 %** |
| program starts/s | 12.2 | **4.3** |
| samples with both cores > 80 % | 35 % | 26 % |
| touch delivery, median / 90th | 15 ms / 5.2 s | **2 ms / 0.5 s** |

- qs is now the main cost: 354 s over 1,203 s of uptime (about 32 % of a core averaged). Others: systemd 46 s,
  j2a-debugd 34 s, labwc 32 s, omarchy-powerd 18 s, arch-ipad-auto-brightness (a Python daemon) 15 s,
  `busctl monitor` 13 s.
- simpledrm: 0.8 updates/s, nearly full-screen at 96 ms each (7.3 % of a core). NAND: 47 reads/s.
- **App drawer:** 81 bottom swipes gave 162 omarchy-overview-changed runs (open and close) and **no
  bottomSwipeFarCommand** (labwc never decided "far").
  - OrchardLinux/packages labwc 0013-bottom-swipe-overview.patch: far = travel ≥ 0.29 × output height, but a
    drag counts as a fast flick until it has run 90 ms slower than 0.6 px/ms.
  - **The user's choice:** a bottom swipe of any length opens the drawer; Home opens the overview.
    - `bottomSwipeOverview="no"` in the three rc.xml copies;
    - omarchy-bottom-swipe ends `OMARCHY_SHELL_IPC_TIMEOUT=10s exec omarchy-shell omarchy.dock openApps`;
    - omarchy-home-button ends `exec labwc --overview`.

    Tried live first: "the swipe opens the app drawer every time".
  - The plain swipe (0002): start in the bottom 20 px, then at least 40 px up within 700 ms, mostly vertical.
- **Buttons:** none reached Linux (the touchscreen was the only input device). Linux fork `59cc455a1`
  `ARM: dts: apple: j1: Add the buttons`: gpio-keys from the ADT /buttons node:
  - Home 36 (KEY_HOMEPAGE), Hold 37 (KEY_POWER), Volume Up 56, Volume Down 50, all active low;
  - the side switch on 3 (KEY_MUTE, a switch).

  The ADT's pin port << 8 | bit gives GPIO port * 8 + bit, which the node's interrupt list confirms.
  - **Power:** omarchy-powerd darkens and locks. There is no lock PIN (no installer ran), so the lock fails and the
    screen comes back.
- dropbear makes a new host key every boot (`-R` on the RAM overlay), so the Mac's known_hosts_j2a_linux entry is
  replaced each boot.
- Built: `j2a-omarchydbg-staging.bin` 282ff0ab…, `j2a-omarchy-staging.bin` 2d48b5a0…, image **61ec0629…** (same
  7 range starts).

## 2026-12-03 13:31–13:43: session 3 (debug/*-session3): buttons work
Image 61ec0629… (gestures), `j2a-omarchydbg-staging.bin` 282ff0ab…. The Mac lost power mid-session and the
loose USB connector needed reseating (the gadget came back at 13:42 as cu.usbmodem1303).
- **Buttons:** gpio-keys and gpio-keys-switch registered. Every press arrived: Home 2, Hold 2, Volume Up 10,
  Volume Down 13, Side Switch 156 interrupts (contact bounce; 50 ms debounce). Home opens the overview and Power
  darkens then relights (the lock fails without a PIN), as designed. Volume and the side switch have nothing to act
  on yet (no audio device).
- **Load (11 min, light use):** idle 71 % (sessions 1/2: 42 %/58 %); both cores > 80 % in 12 % of samples (35 %,
  26 %). By CPU since boot: qs 77 s, systemd 54 s (mostly the 51 s userspace start), wireplumber 18 s (no audio
  hardware), omarchy-powerd 17.5 s, j2a-debugd 17 s, `busctl monitor` (logind signals) 12.8 s, omarchy-mute-switch
  7.8 s.
- systemd-analyze 1 min 25 s, as before. The user saw the desktop sooner: no first-login work with the home seed.
- `orchard-usb-network` fails on every reconnect (status 203/EXEC: busybox udhcpd is not in the image).
  j2a-usbnet's link-local address already serves the cable.

## 2026-12-03 14:00: production build (not yet written or booted)
- **Kernel** `kit/build/j2a-omarchy-staging.bin` (2d48b5a0…): buttons, voluntary preemption with a 250 Hz tick, zoom 2,
  the touch recovery and the debugfs counters (cheap); no debug config or debug command line.
- **Image** `J2A_DEBUG=0` sha256 **e0c6b6a6…** (same 7 range starts). Everything from the measuring boots apart from
  the measuring, plus `kit/omarchy-build/j2a-base/` in every image:
  - `j2a-usbnet` (oneshot): 169.254.77.2 on usb0 for SSH over the cable. It is no longer debug-only, and socat's
    bundle port is gone: pull-debug.sh uses SSH;
  - `j2a-usb-indicator`: a notify-send when the UDC state (`/sys/class/udc/*/state`) enters or leaves `configured`.
    It loops on bash builtins, with no process per check. Tried live: the sample notification showed;
  - masked: orchard-usb-network (busybox udhcpd is absent; it failed on every reconnect), and for the user
    pipewire.service/.socket, pipewire-pulse.service/.socket and wireplumber.service (no audio driver yet).
- Left alone: omarchy-powerd's `busctl monitor` of logind (about 2 % of a core). powerd follows sleep through it.
- The debug image (`J2A_DEBUG=1`, the default) adds j2a-debugd, debug-bundle and mark, and the Qt and labwc debug
  logging.

## 2026-12-03 14:38–15:30: production boot, and the Settings Wi-Fi page
Image e0c6b6a6… (J2A_DEBUG=0) and kernel `j2a-omarchy-staging.bin` 2d48b5a0…: **1 min 10 s** (kernel 21.9 s +
userspace 47.9 s; the debug boots took 1 min 25 s). No failed units. usbnet, the USB indicator, touch and ssh were
active; debugd, orchard-usb-network, pipewire and wireplumber inactive. The user: "a little bit faster".
- **Settings took about 40 s to open, then 81 s.** Measured: no processes spawned; qs at 94-99 % of a core with no
  screen updates. A fresh shell idles at about 0.5 %, and one notification does not change that (the USB indicator
  is cleared). With PipeWire started live there was no change.
  - **By page:** About about 1 %; **Wi-Fi 45-96 % for as long as it shows.**
  - **Cause:** settings/WifiPage.qml's `rows` was a binding over every network, with signal in percent, and
    rebuilt the Repeater's groups and rows on every reading (17 networks in range).
  - **Fix**, tried live:
    - `rows` is a plain property, rebuilt 2 s after Model.wifiStateKey (which leaves the signal out) settles;
    - the signals refresh every 10 s;
    - a rebuild happens only when the JSON differs.

    Over 90 s on the page: about 10 % of a core on average (bursts to 30 % during a scan cycle). Open in 4-16 s.
  - **Left:** an in-place ListModel instead of a rebuilt Repeater would remove the scan bursts.
- Image **a852b8d2…** (production plus the Wi-Fi page fix), same 7 range starts.

## 2026-12-03 15:40–16:20: production image a852b8d2…, the app drawer, and GPU reconnaissance
Boot **1 min 5 s** (kernel 19.9 s + userspace 45.4 s). Settings opens in about 2 s (user).
- **App drawer about 9-10 s** ("always been like this"). `omarchy-shell omarchy.dock openApps` took 9.0 s.
  Launcher.open():
  - ran AppLibrary.refreshIcons(), which starts iconIndexScan (`find` over the icon themes) on every open;
  - re-ran the menu guards (hw checks, default browser, dns, pacman-conf, ...);
  - ran readlink and omarchy-toggle-enabled.

  Live fix: one icon scan per session (read-only root), guard cache 5 min. Three opens took 2.8, 3.3 and 3.2 s.
  The fix is in make-root-image.sh (not yet in an image).

**GPU (the user wants to start the driver).** Gathered read-only:
- **ADT /arm-io/sgx** (13G37):
  - reg `0x5100000 0x18000` (six 16 KiB banks: 0 broadcast and write-only, 1 master, 2 + n core n), interrupt 49;
  - compatible `gpu,s5l8945x` / `gpu,s5l8940x`; clock-gates and power-gates 0x5e, clock-ids 0x129;
  - opengl-standard 0x200 and sgx-duty-*/sgx-max-power (DVFS hints).

  Same window and interrupt as the A5's.
- **ADT /arm-io/pmgr device-clocks** (124 × 44 bytes): GFX_SYS-CLK is index 9 and GFX-CLK index 10, as on the A5. GFX
  (id 0x5e) has parents 0x1f/0x20/0x25 and the address 0x5140000.
- **Live (/dev/mem, read-only):** PS[9] GFX_SYS 0x3f101024 = 0x300 and PS[10] GFX 0x3f101028 = 0x300 (off; FMI0 in
  use reads 0x2ff). The GPU is off under Linux.
- **The kernel tree's drivers/gpu/drm/apple-sgx** (DRM_APPLE_SGX, 4,900 lines; A5 SGX543MP2, from iOS 8.4.1 12H321
  IMGSGX543.kext):
  - power-on through the two PMGR gates, iOS's initSGX, then a check that the master and each core answer
    (core count from CORE_ID, so MP4-aware);
  - Apple's microkernel from `/lib/firmware/apple/sgx543.fw`, which Orchard's recipe extracts from the 12H321
    kernelcache (the device's active one, or the IPSW's) and checks by hash;
  - an experimental render node (uapi/drm/apple_sgx_drm.h; GEM in one GPU address space, TA/3D through the
    microkernel CCB);
  - KMS on the boot framebuffer through the 2D engine (it expects the A5's CLCD); fbcon on the 2D engine;
  - debugfs tools; parameters autoboot, irq, clock_mode, fbcon_gpu.
- **Userspace:** the Mesa driver for SGX is "being written" (uapi comment). It is not in OrchardLinux/mesa
  (branches main, a12-asahi-*); the image's Mesa 26.3.1 has Rogue `powervr` only.
  docs/research/p105-gpu.md and p105-mesa.md are cited but not public. OrchardLinux/gpu covers A7+.
  OrchardLinux/linux has an `a6x-bindings` branch (A6X: SGX554MP4).

## 2026-12-03 16:05: GPU milestone 1 built (power and identity; not yet booted)
- Linux fork:
  - `0c3666868` `ARM: dts: apple: j2a: Add the SGX543MP4`: gfx_sys_ps 0xf101024 and gfx_ps 0xf101028 (the J1 tree's
    rule PMGR + 0x1000 + index * 4, indices 9 and 10); `apple,s5l8940x-sgx` at 0x5100000/0x18000, IRQ 49, those two
    clocks, apple,brn-31195 (conservative, as on the P105);
  - `ad5bf9ccd` `drm/apple-sgx: Build as a module`: registered_fb is not exported, so the fbcon hook works only when
    built in. A module lets J2A load it by hand: built in, it would probe before the USB gadget, and a hang would leave
    no serial (Orchard: USB serial always comes up).
- `VARIANT=omarchygpu` → `kit/build/j2a-omarchygpu-staging.bin` (760deb21…): the measuring kernel with
  `CONFIG_DRM_APPLE_SGX=m`. `kit/build/gpu-modules/`: gpu-sched.ko, drm_dma_helper.ko and apple-sgx.ko
  (depends drm_dma_helper,gpu-sched; vermagic 6.12.0 SMP mod_unload ARMv7 p2v8).
- The image on the iPad (a852b8d2…) is unchanged: no write needed.
- **Plan:** boot it, then over SSH `insmod gpu-sched.ko; insmod drm_dma_helper.ko; insmod apple-sgx.ko autoboot=0`.
  Expect `SGX543MP4 rev x.y.z, 4 core(s) up`; then read debugfs apple-sgx/regs.
  - **Failure modes:** a CORE_ID that is not 0x0119, or a wrong core count (power or clock); a core whose CORE_ID
    differs (initSGX's clock gating); a hang (bus: the gates' order or an extra parent such as 0x25). A hang costs
    a reboot.
  - **Not tried:** the microkernel (autoboot), which needs J2A firmware offsets.

## 2026-12-03 16:15–16:25: GPU milestone 1 passed: the SGX543MP4 powers on and all 4 cores answer
Kernel `j2a-omarchygpu-staging.bin` 760deb21… (image a852b8d2… unchanged). After boot, over SSH:
`insmod gpu-sched.ko; insmod drm_dma_helper.ko; insmod apple-sgx.ko autoboot=0`.
- `apple-sgx 35100000.gpu: SGX543MP4 rev 1.2.2, 4 core(s) up, clocks on`; probe 10.7 ms. `[drm] Initialized
  apple_sgx 0.1.0 … on minor 1`; render node at GPU 0x80800000-0xf0000000, code base 0x9a000000.
- It also took the screen for KMS from the simple-framebuffer node ("2048x1536 at 0xbdb00000, through the 2D engine"):
  card1 and renderD128 appeared beside simpledrm's card0. labwc and qs were unaffected (wlroots stayed on card0).
- It asked for apple/sgx543.fw anyway and reported `microkernel: failed (-2)` cleanly: no firmware.
- **PMGR:** GFX_SYS and GFX went 0x300 → 0x1ff.
- **Registers** (gpu/m1-sgx-regs-20261203.txt):
  - MASTER_CORE 3, CLKGATESTATUS 0xf/0x1f, MASTER_CORE_ID and every core's CORE_ID 0x01194401, revision 0x00010202;
  - each core: CLKGATECTL 0x10055555, CLKGATESTATUS 0x00fbbfff, BIF_FAULT 0;
  - SLC bypass 0x04001e40 (BRN 31195's 0x1e40 included).
- **IRQ 49** requested and off: 0 handled. The driver's interrupt summary prints only cores 0-1 (an MP2 leftover).
- **So** the A5's power-on, initSGX and multicore bring-up work unchanged on the A5X. Next: the microkernel.

## 2026-12-03 16:30–17:00: GPU milestone 2: Apple's microkernel runs on the SGX543MP4, and the 2D engine draws
- **Firmware:** `gpu/extract-sgx543.py`. The tool:
  1. takes iPad2,5 8.4.1 12H321's `kernelcache.release.p105` from Apple's IPSW by byte range (Orchard's remote_ipsw:
     about 9.6 MB of traffic; the user approved the download);
  2. decrypts it with fwkeydb's IMG3 key (keys/p105-12H321.json) through Orchard's legacy_images (a 16.3 MB Mach-O);
  3. reads `com.apple.driver.IMGSGX543` (load 0x80bf1000; __data 0x80c02a20 +0x16094, __const 0x80c008cc +0x730)
     and writes the 64-byte SGX543FW header, then __data and __const.

  sha256 **5f929f35…**, equal to the pin of Orchard's `sgx543-from-kernelcache@1`. gpu/fw/ is local only (Apple
  data).
- **EBUSY at first:** labwc (through seatd) had opened apple-sgx's card1 at hotplug, and apple_sgx_drm_busy refuses a
  boot while a client is open.
  - Fix, live: `export WLR_DRM_DEVICES=/dev/dri/card0` in arch-ipad-login-session.
  - Restarting the session needs `systemctl stop greetd`, ending labwc, removing **/run/greetd.run** (greetd runs the
    initial session once per boot) and starting greetd again.
- `echo 1 > debugfs apple-sgx/boot`: "2D engine: framebuffer 2048x1536 … at GPU 0x90000000", "starting the
  microkernel: code at GPU 0x80000000", **"microkernel is up: host[0] 0x00000001"**. The A5's MP2 microkernel boots on
  the MP4 with the driver's 4-core setup.
- **2D engine:** `fill 0 0 256 256 0xffff0000` done; `bench 50` gave **50 fills of 64x64 in 30.9 ms (617 us each)**.
  IRQ 49 stayed off (the driver polls; irq=1 not tried). Registers after the boot: gpu/m2-sgx-ukernel-20261203.txt.
- **Seen on the panel (user):** a red square at the **bottom-left** of the upright screen, with a smaller yellow one
  inside it (bench's last 64x64 fill). Scanout (0,0) is upright (0, 2047), the bottom-left corner, as rotation 90
  says (scanout (x, y) holds upright (y, 2047 - x)). A 2D-engine copy for simpledrm has to turn the same way.

## 2026-12-03 17:15: GPU-at-boot build (step 1; not yet written or booted)
- Every omarchy kernel now has `CONFIG_DRM_APPLE_SGX=m`; the modules go to `kit/build/gpu-modules/<name>/`. Production
  `j2a-omarchy-staging.bin` is **a14a27fa…**, debug `j2a-omarchydbg-staging.bin` ac4e4e5f….
- **Image c375c1ce…** (J2A_DEBUG=0, same 7 range starts):
  - `/usr/lib/firmware/apple/sgx543.fw` (5f929f35…, from gpu-seed/, local only);
  - `/usr/lib/j2a/gpu/*.ko`, which must match the kernel booted;
  - `j2a-gpu.service` (Before=greetd, `ConditionKernelCommandLine=!j2a.gpu=0`) running `/usr/lib/j2a/j2a-gpu-load`:
    insmod gpu-sched, drm_dma_helper and apple-sgx (autoboot on), then wait up to 20 s for "microkernel is up";
  - `WLR_DRM_DEVICES=/dev/dri/card0` in arch-ipad-login-session;
  - the app-drawer fix (one icon scan per session, guards kept 5 min).
- **Step 2, found in apple_sgx_kms.c:** the driver's card1 already shows a KMS framebuffer through the 2D engine,
  copying damaged rectangles turned by the plane's rotation (M41) and scaled. Its mode is the raw scanout (2048x1536)
  and wlroots leaves plane rotation alone. Plan: card1 presents the upright mode (rotation from the
  simple-framebuffer node) at zoom 2 (768x1024), the copy applies the turn and the scale, and labwc moves to card1.
  - Open questions: dumb buffers are write-combined on the CPU side, so pixman reads during blending may be slow
    (measure); fbcon on simpledrm still draws into the same memory.

## 2026-12-03 17:05–18:30: GPU at boot works; GPU copies give no felt gain; the heat was the backlight
- **Step 1 (image c375c1ce…, kernel a14a27fa…):** j2a-gpu loaded apple-sgx before greetd, "SGX microkernel up" at
  60.7 s; labwc on card0 only; boot 1 min 11 s; no failed units.
- **Step 2, live:** Linux fork `899ef643d` `drm/apple-sgx: Present a turned panel upright, optionally at half size`:
  the turn comes from the simple-framebuffer node's rotation (simpledrm's 90 is DRM_MODE_ROTATE_270), and zoom=2.
  - Loaded with zoom=2: "presented 768x1024 (turn 270, zoom 2)". labwc on card1: output Unknown-2 768x1024, transform
    normal, scale 1. 93 % idle.
  - **The user felt no difference** ("the same kind of sluggish"): the copy was about 7 % of a core; the
    sluggishness is qs and labwc rendering on the CPU. Parked.
- **Heat** ("really really hot, even on idle"):
  - The GPU was powered down by hand. `rmmod apple_sgx` oopsed (`apple_sgx_mmu_unmap` from `sgx_gem_free`,
    `drm_gem_fb_destroy`: a framebuffer freed after the page tables) and left the module stuck at -1 and two
    udev-workers in D (load 2.4). The PMGR writes ((v | 0x300) & ~0xf, GFX then GFX_SYS) gave GFX 0x0 and
    GFX_SYS 0x300. The iPad still did not cool.
  - **The bq27540 gauge**: Orchard's `apple-hdq-battery` (CONFIG_BATTERY_APPLE_HDQ, which names the J1) was off in
    our config. Loaded as a module live: "29%, 3691 mV, -1201 mA, 2779/9790 mAh, 202 cycles", battery 43.1 °C.
  - **Backlight sweep** (mean battery current): 2047 → -1.20 A, 614 (30 %) → +0.31 A, 0 → +0.34 A, 819 (40 %) →
    +0.23 A. **Full brightness costs about 1.5 A, 5.5 W.** omarchy-powerd restores /var/lib/omarchy-powerd/brightness
    and uses full without it, and the RAM overlay loses it every boot. At 40 % the battery went to 38.0 °C, charging
    at +0.30 A.
- **SoC die sensor** (ADT /arm-io/tempsensor, 0x3f10d000, "PMGR SOC Die Temp Sensor"): CTL0 0x00080004, CTL2
  0x01005b0a, fuse slope 0x00190100, readBK 0 (not running; starting it needs the control register's meaning).
  The PMU has six thermistors (tdev1-6: dock, WLED and charger, H4G (the SoC), Wi-Fi, NAND, bridge flex) behind its
  ADC.
- **Built: kernel d7624d44…** (CONFIG_BATTERY_APPLE_HDQ=y) and **image eef82060…**:
  - brightness seeded 819;
  - j2a-gpu only with `j2a.gpu=1` (or run /usr/lib/j2a/j2a-gpu-load by hand); labwc on card0.

## 2026-12-03 18:45: what the iPad mini 4 (J96) GPU desktop teaches (OrchardLinux/orchard devices/j96, OrchardLinux/gpu a8)
- **J96:** "gpu_desktop = working: PowerVR Apple A8 via Zink on simpledrm". The display is still simpledrm (a CPU copy);
  the GPU renders, through Mesa's imagination Vulkan driver (kernel powervr, Rogue GX6450) with GL on Zink, chosen by
  arch-ipad-login-session when a powervr render node and powervr_mesa_icd.json exist. **Not usable on the SGX543:**
  Series5XT has no Vulkan driver and no public GLES Mesa driver (Orchard's p105-mesa is unpublished).
- **GPU-PLAN.md M8:** "Even on the A10, Labwc on the GPU was slower than pixman: about 3× the CPU, about 240 MB more
  memory, scroll p99 26 ms against 19 ms." This agrees with our step 2: the gain is in app and toolkit rendering, not
  compositing or copying.
- **a8/n102/POWER.md, GPU idle:**
  - firmware parking between jobs (CONTROL +0x28);
  - a host idle timer (40 ms, then 5 ms);
  - **runtime PM autosuspend after 1000 ms, which stops the firmware and powers PS_GFX off**;
  - the lowest performance state by default;
  - global automatic clock gating set by the driver.

  This is the model for apple-sgx, which keeps clock_mode=1 (always on) with no idle power-off: use clock_mode=2,
  the microkernel's POWER commands (1 off, 2 idle, 3 resume) and runtime PM that turns GFX/GFX_SYS off.
- **POWER.md, the USB charge grant:** the iPod drained on a Mac under GPU load because the host's Apple vendor grant
  (1000 mA extra) reached nothing. The fix sends dwc2's vbus_draw to the PMU input limit, with iOS's ramp and a
  5-40 °C / 3.2-4.35 V window. On J2A the kit's charge-up sets PMU 0x3e to about 1 A blind. Worth checking whether
  the Mac grants more than 500 mA without the vendor request (at 40 % backlight we charge +0.23-0.30 A).

## 2026-12-03 23:27: image eef82060… and kernel d7624d44… booted
Written and verified. Boot 1 min 9.7 s (kernel 21.4 s + userspace 48.3 s), no failed units. j2a-gpu inactive (no
j2a.gpu=1), apple_sgx not loaded, GFX_SYS and GFX 0x300 (off). **Battery** (built-in gauge): Charging 69 %,
3.953 V, +0.162 A, 29.6 °C. **Backlight 819/2047** (the seeded 40 %).

## 2026-12-03 23:45: Wi-Fi joins and reaches the internet; the password prompt fix
- **Settings' Wi-Fi password field lost focus as the user typed:** the keyboard closed and focus went to Settings'
  search. Cause: our WifiPage rows rebuild (the 10 s signal refresh, a settled scan). PasswordRow is inside its
  network's row in the Repeater, so a new list destroys the field. Fix: refreshRows() does nothing while askingSsid
  is set, and runs once when it clears. Tried live, then put in make-root-image.sh.
- **Joined the user's phone hotspot from Settings:**
  - nmcli: wlan0 connected; 10.200.57.254/24 by DHCP; 2452 MHz (channel 9), −38 dBm, 65 Mbit/s rx and tx
    (BCM4330, HT20 single stream);
  - DNS resolves (A and AAAA), and `curl https://example.com` → 200;
  - ping 1.1.1.1 lost 2 of 3 (159 ms): the hotspot's ICMP throttling or brcmfmac power save; not checked.
  - Credentials are in NetworkManager's RAM overlay only (lost at power-off).

## 2026-12-04 00:20–00:50: the L2 cache was off; now on (reset latencies)
- **The CPU runs at 1.0 GHz** (pmccntr measured against the 24 MHz counter at boot); NEON and VFPv3 are on.
- **The 1 MB L2 was off:** PL310 CTRL 0, AUX 0x02070000, both latencies 0x777, prefetch off (read from Linux). The J1
  tree had no `arm,pl310-cache` node; the P105's says iBoot leaves it off and Linux ran without it until 2026-09-27.
  bench/membench.c (static, kit toolchain), L2 off: latency 64 KiB-1 MiB 81-164 ns, memcpy 335-340 MB/s.
- Linux fork `ac1edee66` `ARM: dts: apple: j1: Switch on the L2 cache`: the P105's node (PL310 + CIF 0x3fd00000;
  mach-apple writes CIF+0x1020=1 and +0x1120=0x80000100) with the J1/J2A ADT values (tag and data 0x110 as
  <2 2 1>, aux 0x72100000, power 0x2).
  - **First boot:** "L2C-310 cache controller enabled, 16 ways, 1024 kB", and the NAND bring-up read fine (status
    0x40). But the **SFTL failed with -74 (EBADMSG)** and /init fell back after 120 s. h2fmi-ro moves data by PIO
    (readl of FMI_DATA), so there was no DMA coherency problem: the <2 2 1> RAM latency corrupts reads on the A5X.
- `627403bfe` `ARM: dts: apple: j1: L2 at the reset latencies for now`: <8 8 8> (iBoot's 0x777).
  Kernel bd8eb226…:
  - SFTL loaded at 11.6 s (before 15-16 s); root mounted; boot **45.4 s** (kernel 14.7 s + userspace 30.7 s), down
    from 1 min 9.7 s;
  - membench, L2 on: latency 64 KiB 26.1 ns, 256 KiB 45.6, 512 KiB 49.7, 1 MiB 73.4 (2.2-3.1× faster); memcpy
    256 KiB 465 MB/s (+39 %);
  - the 8 MiB memcpy (272 MB/s) and the compute loop (2.24 s against 2.04 s) were measured 20 s after boot, during
    qs's startup.
- **Next:** find the fastest safe latency between <2 2 1> and <8 8 8> (the SFTL's checks catch corruption); try the
  ADT's prefetch-features 0x30000000 (data and instruction prefetch); bench on an idle system.

## 2026-12-04 01:00: native resolution with the L2 on
- `kit/scripts/build-kernel-j2a.sh` takes `J2A_ZOOM=1|2` (default 2). Kernels: native `j2a-omarchy-staging.bin`
  6103a08b… (`simpledrm.zoom=1`); half-size bd8eb226… is kept as `j2a-omarchy-staging.zoom2-L2.bin`. boot-j2a.sh only
  accepts a file whose name is in its SHA256SUMS: boot the build under its own name.
- Native: "presenting 1536x2048 (zoom 1)"; Omarchy chose scale 2 itself. Boot **51.4 s** (14.989 s + 36.370 s), against
  45.4 s at zoom 2. No failed units.
- **The user:** sharper; "still pretty responsive, a tad bit choppy than the previous boot (zoom 2 with L2), but still
  miles faster and responsive than the last time it was on" native (without L2). It boots and reaches home much
  faster, launches apps in about a second, and is responsive to touch.

## 2026-12-04 14:30–15:10: prefetch, a GPU slip, Home as on iOS, Power without a PIN
- **L2 prefetch:** Linux fork `c8f9cab9e` `ARM: dts: apple: j1: Prefetch into the L2` (`prefetch-data`/`prefetch-instr`;
  this tree reads them without the `arm,` prefix). Boot log "L2C-310 ID prefetch enabled, offset 1 lines";
  PREFETCH_CTRL 0x30000000, AUX 0x36470000; SFTL loaded; boot 51.7 s. membench (idle, native, L2 on), no prefetch
  against prefetch: latencies equal; memcpy 8 MiB 299 → 285 MB/s, 256 KiB 864 → 745 MB/s. No measurable gain.
- `J2A_ZOOM` now defaults to 1 (native). Production kernel 4ca825a0… (native, L2 <8 8 8>, prefetch).
- **GPU:** the user asked to try GPU rendering. There is none to try (no SGX userspace driver), only the 2D-engine copy.
  Baseline before anything: GPU off, idle, +0.321 A (charging), 29.3 °C. The user then said not to turn it on.
  The stopped command had already run the insmods (my error). apple_sgx was unloaded cleanly, because no client had
  opened card1, and GFX_SYS and GFX read 0x300 again.
- **Home, as on iOS** (the user's choice): one press puts the app drawer away and minimizes every window, through new
  shell IPC `shell minimizeAllWindows` (AppLibrary.minimizeAllToplevels sets each Quickshell Toplevel.minimized), with
  a centre open still only closing it; two presses give the overview. Tried live; in make-root-image.sh (HOMEIOS).
- **Power** relit the screen with "Unable to lock, the screen stays on": powerd darkens only after a successful lock,
  and there is no /etc/pam.d/omarchy-lock-password (no installer ran). powerd now treats no PIN as nothing to lock.
  There is no system suspend (/sys/power/state empty, logind CanSuspend "na"), so the screen stays dark until Power or
  Home. The user: "power button works now, screen stays dark". In make-root-image.sh (NOLOCK).

## 2026-12-04 15:20–16:10: L2 at <4 4 2>, and a NEON screen copy
- Image **25a0746e…** written and verified: Home as on iOS, Power without a PIN, the Wi-Fi prompt guard, and the rest.
- **L2 <4 4 2>** (Linux fork `220fd3810`, kernel f48d7569…):
  - SFTL loaded; boot 47.2 s;
  - **bench/memstress.c** (2 threads × 120 s, 16 MiB written, copied and verified twice per pass, plus strided reads):
    166 passes, **0 errors**;
  - membench: latency 64 KiB 15.8 ns, 256 KiB 27.6, 512 KiB 31.6, 1 MiB 39.2 (from 26.3/45.3/49.6/74.5 at <8 8 8>);
    memcpy 256 KiB **1522 MB/s** (from 864).
- **The copy, measured** (simpledrm_copy counters over three drawer open/close cycles, native, scalar): 41 updates of
  3146 kpx (full screen), **73.6 ms each, 23.4 ns a pixel**, worst 81.3 ms; 3.0 s of copying in 24 s.
- Linux fork `d90efddd0` `drm/tiny: simpledrm: Gather turned tiles with NEON`:
  - simpledrm_neon.c (arm_neon.h only, CC_FLAGS_FPU, built in only) transposes 4x4 blocks with VTRN for the unzoomed
    rotation-90 tiles; the scalar loop stays for the rest;
  - checked against the scalar mapping on 2000 random tiles under QEMU: 0 wrong pixels.
  - Kernel 682fb7ab…, same test: 104 updates (2484 kpx), **28.6 ms each, 11.5 ns a pixel**, worst 43.6 ms; boot 45.8 s.
  - The user: the screen looks right; the drawer opens a little faster and now shows "a very choppy animation instead of
    … just appearing". Launcher reveal is 0 ms without a GPU, so this is the drawer drawing in stages, now visible
    because frames get through.
- **L2 <3 3 1>** (Linux fork `40bd2430e`, kernel 54990d3b…): no root and no serial shell. /init did not fall back,
  and ttyGS0 never answered, so corruption likely reached the kernel itself. Restarted with Power+Home. Linux fork
  `917df3e20` `ARM: dts: apple: j1: Keep the L2 at <4 4 2>`. **<4 4 2> is the J2A's L2 timing** (<8 8 8> safe and
  slow, <3 3 1> and <2 2 1> corrupt). Kernel c03c73e2… (native, L2 <4 4 2>, prefetch, NEON copy).

## 2026-12-04 16:30–18:00: the drawer in one piece, the shell's QML compiled ahead, Firefox defaults
All measured live (RAM overlay) on kernel c03c73e2… with image 25a0746e…, then built into the next image.
- **The drawer** (bench/drawerprobe.py, open/close over IPC; `qt.scenegraph.time.*` showed rendering was only 100–200 ms
  an open):
  - The cause of the 2.2 s of main-thread CPU on *every* open: the launcher laid itself out from its window's size,
    and the window is unmapped while closed. Each open it reported 0, then a part size, then the screen: phone layout,
    a half layout, then the pad layout, each re-creating every page Loader and tile (3–4 rebuilds an open).
  - Fixes (kit/omarchy-build/j2a-shell/drawer-fast.py):
    - layout from the screen;
    - on the software desktop, the window starts below the bar and is opaque (labwc then culls everything under it);
    - its first frame is the whole drawer (no transparent hold, no fade), and close unmaps without an emptied frame;
    - the wallpaper's window is opaque (it was "transparent": labwc cleared, then blended a full-screen image).
  - Per open: shell main thread **2.2 s → 0.35 s**, first frame **2.4 s → 0.6 s**, labwc **96 → 11–15 ticks**. The
    shell now renders one frame (67–91 ms) per open. The wallpaper alone: labwc −20 % per full-screen frame. Idle is
    one update a minute (the clock).
- **The shell's start** (startthreads: thread CPU and IPC-ready time after a restart):
  - `qt.qml.diskcache` showed Quickshell's own 111 files load as `qs:@/qs/…` URLs, which Qt's disk cache refuses
    ("File has to be a local file."): compiled on every start. Only the 91 plugin files (file://) were cached. Also,
    the plugins' cache entries check their imports' compiled bytes, so any change to how the core is compiled makes
    them all recompile once.
  - **qs-unitcache** (kit/omarchy-build/qs-unitcache/): a Qt unit-cache hook (QQmlPrivate::QmlUnitCacheHookRegistration,
    the mechanism qmlcachegen's loaders use), preloaded into qs only and removed from its own LD_PRELOAD. It serves
    `qmlcachegen --only-bytecode` output for every file under the shell, qs:@ and file:// alike, mmapped. A unit is
    used only while its source has the exact mtime it was compiled with (the iPad's clock is not set, so "newer
    than" cannot be trusted). Built in the omarchy-a armv7h builder against the iPad's own Qt 6.12.1 headers. The
    units are compiled in the image build (chroot, qemu), after every shell patch.
  - 187 files served, 0 compiled; QML loader thread **9–16 s → 1.9 s** of CPU; shell IPC up **20–29 s → 5.7–9.5 s**
    after a restart. No new warnings (the same set as the boot log). Screens checked by screenshot (grim).
  - labwc's autostart also gets QS_DISABLE_FILE_WATCHER=1 and QS_NO_RELOAD_POPUP=1, as omarchy-launch-shell sets.
- **Firefox 157** (fxbench: a throwaway profile, all Firefox processes' CPU for 75 s from launch, offline):
  - defaults for this hardware via AutoConfig (j2a-firefox/fx-prefs.py; no Fission, no preallocated process, no disk
    cache on a RAM disk, no telemetry/studies/Pocket/sponsored feeds/local AI, no speculative connections, no cosmetic
    animations, accessibility off): first start **70–76 s → 53–56 s** of CPU, **11 → 7** processes, ~280 MiB less
    resident;
  - a clean seed profile with its startup cache (fx-seed.sh: made at its final paths in a private mount namespace,
    nothing browsed, keys/logins/cookies/session/telemetry state removed; local to the image): first start of a boot
    **55 → 48 s**.
- Not done: Firefox itself remains slow on two A9 cores with software WebRender; rendering it at a lower buffer scale
  would be the next lever, at the cost of sharpness.
- **On the image** (c1c0d763…, production; written from iOS at 7.1 MB/s and verified, booted 19:23): system up in
  46 s; 187 shell units served from the image, 0 compiled; IPC up 5.7 s after a restart; drawer open 0.74 s (first)
  / 0.43 s of shell CPU, first screen update 1.0 / 0.6 s, close ~0.04 s. Firefox's first launch of the boot used
  84 s of CPU in 75 s (7 processes, 717 MiB) with the seed's startup cache reused, against 48 s measured with a warm
  page cache, i.e. libxul read cold from NAND. Later launches (run on the iPad, nohup): 44.0 s with 62 MiB still read
  from storage (busy until ~41 s), then 37.6 s with 5 MiB (busy until ~37 s), 7 processes, ~700 MiB. The first
  attempt at that re-run was lost to a USB drop (the iPad itself stayed responsive). The person's own take: touch on point, Firefox launches and loads faster, everything a bit faster.

## 2026-12-04 19:50–21:10: screen rotation (built; not yet written or booted)
- **What was missing.** omarchy-a's rotation daemon (`/usr/libexec/arch-ipad-rotate-output`: iio-sensor-proxy,
  debounce, rotation lock, `wlr-randr --transform`) exited with "no accelerometer". The ADT has one:
  `/arm-io/i2c2/accelerometer` = `accelerometer,lis331dlh` at 0x19 (orientation `<0x1 0xff00 0x10000>`), on i2c2
  (0x3400000, irq 0x14, clock-gates 0x52 whose device-clocks entry gives power-state index 0x4f, PMGR 0xf10113c;
  pins 0xa00/0xa01 = gpio80/81), with gyro,ap3gdl at 0x68/0x6a and als,tsl2581 at 0x39.
- **labwc turning the picture is too slow** (live, 19:35): `wlr-randr --transform 90` cost labwc 2.5 s of CPU, a
  drawer open/close afterwards gave 26 screen updates at ~0.3 s each (843 ms of copy) against 3-5 upright.
- **Linux fork** (local, not pushed):
  - `4e69753e0` `ARM: dts: apple: j1: Add I2C2 and the accelerometer` (st,lis331dlh-accel, mount matrix x, -y, z
    from the ADT; polled, no interrupt pins);
  - `65192f2c4` `drm/tiny: simpledrm: Offer a turned scanout in its own shape too, and flip`: a second mode in the
    scanout's own shape (2048x1536, copied unturned: a plain memcpy per row) after the preferred upright one, and a
    writable `simpledrm.flip` that turns either a further 180 degrees (the scanout reversed in place when it changes,
    so nothing has to redraw). One mutex orders it against the copies.
  - kit: omarchy kernels build st_accel in (`IIO_ST_ACCEL_3AXIS`, `_I2C_3AXIS`, `ST_SENSORS_CORE`, `_I2C`).
  - **Kernel 53c4a7c9…** (`build/j2a-omarchy-staging.bin`), no new warnings.
- **Image** (`j2a-rotate/`): `rotate-patch.py` gives the daemon a J2A path: orientation → mode + flip + a libinput
  calibration matrix for the portrait digitizer (a marked `<libinput>` block in ~/.config/labwc/rc.xml, then
  `labwc --reconfigure`); labwc stays at transform normal. normal = upright, no flip, identity; bottom-up = upright,
  flip, `-1 0 1 0 -1 1`; left-up = 2048x1536 (Home on the left, by the turn-90 geometry), `0 -1 1 1 0 0`; right-up =
  2048x1536 flipped, `0 1 0 -1 0 1`. tmpfiles makes the flip parameter writable by group video.
  - The auto-brightness shortcut now tests for an IIO light sensor (in_illuminance_*), not for any IIO device, or
    the accelerometer would bring back its 3.5 s Python calls.
  - **Image edc5bc9e…** (production), 724598 blocks in 7 ranges; copies `.rot1`.
- To check on the hardware: the accelerometer's axes (iio-sensor-proxy wants negative raw Y upright; a udev
  ACCEL_MOUNT_MATRIX fixes it without a rebuild), which landscape each flip shows, touch in all four, and whether
  labwc's reconfigure applies the matrix to the digitizer already open.

## 2026-12-04 21:38–22:10: rotation on the hardware
- Kernel 53c4a7c9… and image edc5bc9e… (written over USB after a cable change; usbmuxd had stopped listing the iPad
  on the old cable). Boot fine; `st-accel-i2c 1-0019`, iio:device0 `lis331dlh`, mount matrix `1, 0, 0; 0, -1, 0; 0, 0,
  1`; iio-sensor-proxy active; `simpledrm/parameters/flip` root:video 0664.
- **Works in all four** (the user: "screen rotation worked, the animation is janky but it works as it should").
  Raw upright portrait Y +912 (so -912 after the matrix, as iio-sensor-proxy wants). Daemon log: normal →
  1536x2048, left-up → 2048x1536, bottom-up → 1536x2048 flipped, right-up → 2048x1536 flipped.
- **A turn, timed** (`turnprobe.py`): the mode change 0.65-0.7 s for the command, 4 screen updates until 1.4 s,
  labwc 0.7 s of CPU; `labwc --reconfigure` (the touch matrix) 0.36 s; a flip write 73 ms; **the shell 3.9 s**.
  Per thread: QQuickPixmapReader 5.5 s (to landscape) and 2.9 s (back), the main thread 0.2 s. The only file
  opened was the theme's 01-mountain-horses.webp: the lock service's hidden pre-decode (plugins/lock/Service.qml,
  sourceSize = the screen's width and height, shared with LockView's decodeSize) decoded the WebP again for the
  swapped size. The desktop wallpaper was already orientation-free (Background.qml's square decode in touch mode).
- **Fix** (`j2a-rotate/lock-square.py`, tried live): on a tablet both ask for a square of the longer edge. **A turn
  now costs the shell ~0.4 s** of CPU (main 0.23-0.25 s, the rest pooled threads); the image loader does not run.
- Image rebuilt with it (in make-root-image.sh after rotate-patch.py, before the QML precompile).
- **Image eb94b216…** (rotation + the lock fix; 225 QML units compiled, 0 failed); copies `.rot2`. Not yet written.

## 2026-12-04 22:10–22:40: the side switch locks rotation; a Wi-Fi scare
- **Side switch → rotation lock** (the user's choice; `j2a-rotate/side-switch.py`, tried live): omarchy-mute-switch
  already follows the switch (gpio-keys-switch, KEY_MUTE held while on, debounced, read at the session's start); its
  position now sets omarchy-rotation-lock's file (on = locked) with an OSD ("Rotation locked", the control centre's
  lock glyph). The rotation daemon, the control centre toggle and the Display page read that file.
  `~/.config/omarchy/side-switch` = `mute` restores the mute. Side effect: the mute path had been retrying every 2 s
  ("Could not connect to PipeWire": no PipeWire in this session), a wpctl each time. The user: "lock switch and touch
  both fine" (touch checked in landscape).
- **Wi-Fi "nothing happens"** after the password: NetworkManager's audit said `connection-add-activate … pid=3605
  uid=1000 result="fail" reason="Not authorized to control networking."` pid 3605 was the shell restarted over SSH
  for the lock test: in orchard-ssh.service's cgroup, not the login session's, so polkit's active-session rule did
  not apply. Moved into session-c1.scope, Wi-Fi joined. Not an image problem; the bench's qsrestart.py now puts
  what it starts into labwc's session cgroup first.
- Image rebuilt with lock-square and side-switch (copies `.rot3`).
- **Image 4136bb5e…** (rotation, lock-square, side-switch; 225 QML units, 0 failed), with kernel 53c4a7c9…. Not yet written.
