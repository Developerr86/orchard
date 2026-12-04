# iPad 3 (GSM), J2A: first bring-up, RAM boot and the 32 GB NAND

What it took to boot Linux on an iPad3,3 (A5X, S5L8945X, board 0x04) from a jailbroken
iOS 9.3.6 (13G37), and to read its 32 GB Hynix PPN flash through Orchard's FTL. Everything here ran on
one unit, from RAM, on 2026-12-02. Nothing was written to the NAND by Linux. The kernel side (the J2A device
tree, the J1 touch fix, the read-only NAND driver and SwissPPNFTL on 8 KiB pages) is the `j2a-bringup`
branch of [Developerr86/linux](https://github.com/Developerr86/linux/commits/j2a-bringup), eleven commits on OrchardLinux/linux `armv7` @30699238. The host tools,
scripts and the dated lab notes are in [`devices/j2a/bringup/`](../../devices/j2a/bringup/).

References: the [J1 entry](../../devices/j1/README.md) and Stephen Cox's
[cascadia-j1-boot](https://github.com/stephencox/cascadia-j1-boot) (the RAM-boot kit this follows),
[Project Cascadia](https://github.com/rzxvx/Project-Cascadia) and the
[P105 16 GB bring-up](p105-16gb.md) (the only 32-bit board that installs).

## Summary

| Area | Result |
|---|---|
| Boot chain | J2A iBSS/iBEC (iBoot-2817.60.2) patched at the J1 sites; kloader → iBSS (kDFU) → raw-go iBEC → loader + zImage + DTB |
| Kernel | OrchardLinux/linux `armv7` @30699238, GCC 11.4 with the J1 kit's config; `Linux j2a 6.12.0 SMP`, both Cortex-A9 cores |
| Device tree | `s5l8945x-j2a.dts` includes J1's and sets the J2A identity ([719cf216](https://github.com/Developerr86/linux/commit/719cf216f)); the modem left unclaimed; J1 gains `touchscreen-inverted-y` ([c56f9237](https://github.com/Developerr86/linux/commit/c56f92378)) |
| Display, backlight | RAM boots: simplefb 2048×1536×32, fbcon rotated to portrait. Omarchy: simpledrm presenting 1536×2048 upright, turned in the kernel's copy (section 10); WLED backlight dims and wakes |
| Touch | Z2 firmware and calibration loaded; axes verified at the four corners |
| Wi-Fi | BCM4330 over HSIC, firmware 5.102.30.56 loaded, `wlan0` with the unit's MAC; Omarchy's Settings lists nearby networks (association not tried) |
| USB | g_cdc: ACM root shell and ECM networking (used for bulk NAND dumps at up to 5.9 MB/s) |
| Charging | the kit's `charge-up` raises PMU 0x3e from 0x02 (~100 mA) to 0x4a (~1000 mA) |
| NAND | new read-only driver (8 KiB pages, CE0+CE1); 16 read-only MTDs; Orchard's SFTL ported to 8 KiB pages |
| Storage | iOS's disk as read-only `applesftl0`; LwVM p1/p2; iOS's System HFSX mounts read-only and reads 9.3.6 / 13G37 |
| Install | **Omarchy A runs from the iPad's flash**: 8 GiB LwVM partition 3 written from iOS, mounted read-only through the SFTL with a tmpfs overlay; boots to the home screen in about 1 min; app drawer, Settings, notification and control centres usable by touch, slowly (software rendering) |

## 1. Why J2A was "known" only, and what differs from J1 and P105

J2A is the GSM iPad 3. Its device tree (ADT, decrypted from 13G37's `DeviceTree.j2aap.img3`, keys
from tihmstar/fwkeydb) is J1's plus the cellular parts:
- `/baseband` (`baseband,n90`), `/arm-io/uart1` (0x2600000, IRQ 22), and an HSIC baseband port on usb0;
- identity values (compatible `J2aAP`, USB product id 0x12a6, publish criteria, tethering and GPS flags).

PMGR, GPIO, I2C/PMU, SPI1/touch, CLCD/eDP, `flash-controller0` and USB1 (Wi-Fi) are unchanged.
The baseband's pins do not collide with any pin J1's tree uses. These are Linux GPIO = hi byte × 8 + lo byte:
- 2 bb_rst, 38/60/98 HSIC ready lines, 45 radio_on, 46 reset_det, 48 bb_diag_ready, 59 bb_gpio, 82/84 uart1;
- PMU GPIO 4 bb_on, 10 bb_usb_mux, LDO 0x20e.

The real difference is the NAND. A live, read-only IORegistry probe on iOS (`bringup/probe/nandprobe.c`, no user
client and no flash I/O) showed:

| | iPad3,3 (this unit) | P105 16 GB | P105 64 GB |
|---|---|---|---|
| Packages | 4 × Hynix PPN 1.6, fw `020076P`, ce-bitmap 0x303 (CE0+CE1 on each bus) | 2, CE0 only | 2 |
| CAUs | 2 per package, 4 per bus, **8 lanes** | 2 per bus, 4 lanes | 8 per bus, 16 lanes |
| Blocks × pages | 2048 × 256 (128 SLC) | 1064 × 256 | 2088 × 128 |
| Page | **8192 + 32 OOB** (raw 8224), 2 logical 4 KiB pages | 16384 + 64, 4 | 16384 + 64, 4 |
| Exported 4 KiB pages | 7,812,500 (32 GB) | 3,906,250 | 15,625,000 |
| FTL | AppleSwissPPNFTL (ppn-ftl-ver 2) | same | same |

At the start, `mtd-apple-h2fmi` accepted only PPN 1.5 with 16 KiB pages on CE0, and `apple-sftl-core` assumed four
chunks per page and knew only the 16 GB and 64 GB layouts.

## 2. Boot chain

The J1 kit's chain applies unchanged at the same offsets. `bringup/tools/build-bootchain.sh` is a macOS port of the
kit's builder. It reproduces all six of the kit's J1 hashes:
- **iBSS** (kloader's payload): iBoot32Patcher `verify_shsh` patch at 0x66fe. The USB wait for iBEC at 0x9fe00000 is kept.
- **iBEC** (plaintext IMG3 over USB): `verify_shsh` at 0x1a08c. `go` gets the raw-go patch at file 0x119e
  (`4ff00040 0690 1be0`: store 0x80000000 to the entry slot, branch to 0x11a4), and the jump helper's teardown at
  0x1d8b0 is NOPed (28 bytes), so iBoot's scanout survives.
- The J2A patch sites are byte-identical to J1's. Only the boot-args string sits one byte later (0x3fca8).

`bringup/kit/scripts/boot-j2a.sh` runs the chain from macOS:
1. Check the hash of every image.
2. Refuse anything but iPad3,3 13G37 (iOS side), then CPID 0x8945 / BDID 0x04 (DFU and Recovery).
3. Copy kloader and the iBSS over SSH (or USB via `iproxy`) and run kloader. **Tap the top button once.**
4. Send iBEC, then `setenv loadaddr 0x80000000`, the staging image and `go`.

The gadget (0525:a4aa) answers about 3 s after `go`. Afterwards, power + home returns to iOS; the jailbreak is
semi-tethered, so it has to be re-run.

## 3. Kernel and first RAM boot

- **Kernel:** OrchardLinux/linux `armv7` @30699238 (the commit in `kernel/upstream-armv7.lock`).
  - multi_v7_defconfig plus the kit's `j1ap.config`, built with GCC 11.4. The kit's loader hooks the decompressor at
    offsets that hold only for that compiler, and its `build-staging.sh` checks all 19 hook words.
  - The initramfs is the kit's userland plus the unit's own files, read on iOS: `J2a.mtprops`, the Wi-Fi trx/txt (all
    byte-identical to J1's), the 1024-byte multi-touch calibration from the IODeviceTree, and the Wi-Fi MAC.
  - `CONFIG_MTD` was off for the first boots.

First boot, 2026-12-02 11:04, two CPUs (the prebuilt `maxcpus=1` fallback was not needed):

| | |
|---|---|
| CPU | both A9 cores at ~1.0 GHz (watchdog calibration), AIC timer and IPIs PASS |
| RAM | MemTotal 974448 kB |
| Display | simplefb 2048×1536×32; `fbcon=rotate:1` |
| Touch | `S5L8940X Capacitive TouchScreen` on input0; Z2 firmware via SPI |
| Wi-Fi | BCM4330 (0a5c:bd19, "P=J2 p=3.1"), firmware 5.102.30.56 |
| Charging | PMU 0x3e 02 → 4a |
| Errors | only `regulatory.db` missing |

**Touch orientation.** In raw values (0-4096), the first boot gave:
- top-left (28, 3947), bottom-right (3958, 0), middle (2051, 2136);
- a left-to-right drag with x 81 → 4022.

`apple-z2.c` honours `touchscreen-inverted-y`; P105's tree sets it, J1's does not. With it set (J2A tree):
- top-left (94, 156), bottom-right (3987, 4096), middle (1941, 2020);
- drag x 23 → 3938 at y ≈ 2000, 71 samples.

**J1 probably needs the same property.**

## 4. NAND: a read-only probe

`drivers/misc/apple-h2fmi-ro.c` ([4d6a65f4](https://github.com/Developerr86/linux/commit/4d6a65f4e)) is a new driver. It is cut down from `mtd-apple-h2fmi.c` to its read sequences
and generalised to any CE in the ADT's ce-bitmap and any page length.

**Read-only by construction:**
- The only command table is 10 entries: `92 97`, `77 7d`, `77 00`, `7a`, `0a 37`, `ee e7`, `90`, `ff`, `ef`, `e7`
  (checked in the compiled object).
- Program (8A/17) and erase (6A D7) are absent, and there is no data-in path.
- Set-feature (EF) is accepted only inside the power-state setter (feature 0x180 = 2, volatile).

**Safe around the hardware:**
- Probe touches no registers.
- Every command first checks the four PMGR power states: FMI0, FMI0-BCH, FMI1 and FMI1-BCH, at 0x3f1010e0..ec.
- Those come from ADT device-clocks entries 59-62, which carry PS indices 0x38-0x3b. The same rule gives SPI1 0xf101104
  and USB1-REG 0xf1010b4, both already in use on this board.

**Session 1** (`/dev/h2fmi-ro` commands, host `bringup/tools/nandro.py`):
- **Controller state.** Clocks on, but **iBEC leaves both buses in SDR** (FMC_ON 1, IF_CTRL 0x31111), not iBoot's DDR.
  The P105 path that reuses DDR does not apply here.
- **`sdr-bringup`.** NAND reset, read ID, then power-state async on all four packages; then IF_CTRL 0x23210 (the P105
  timing). Every package answers `"PPN" 01 00 06` (PPN 1.6).
- **Parameter pages.** Byte-identical on all four: caus 2, cau_bits 3, blocks 2048 (bits 11), pages 256 (bits 8),
  128 SLC pages, raw 8224.
- **Bad-block features 0x84 / 0x184.** Identical on all four: blocks 2040-2045 in both CAUs, plus block 7 in CAU 1.
  They are reserved for the VFL, not worn.
- **Addressing.** Row = page | block << 8 | CAU << 19. The SLC view sets bit 22. An SDR page read sends the byte count
  (8224) and the row.
- **Lanes.** The striping counters in data pages give **lane = bus + 2·(2·CE + CAU)**:

  | lane | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 |
  |---|---|---|---|---|---|---|---|---|
  | (bus, CE, CAU) | 0,0,0 | 1,0,0 | 0,0,1 | 1,0,1 | 0,1,0 | 1,1,0 | 0,1,1 | 1,1,1 |

- **VFL bootstrap.** SLC page 0 of **block 2041** on every lane: OOB `20 ff ff 00`, and member table = block 2041 on
  lanes 0-7. Blocks 2042-2047 answer 0x45 at that coordinate.

**VFL parse.** `bringup/tools/sftl_vfl.py` applies Orchard's `sftl_vfl()` checks offline:
- Four identical copies per page and unbroken age chains.
- Group 0 (lanes 0-3) is full (128 pages); group 1 (lanes 4-7) has 36.
- The checkpoint is group 1 page 35: +10 = 16, and **FTL superblocks = VFL superblocks = 2032**.
- The lane tables leave out block 0 and 2032-2047 everywhere, and 2031 on lanes 0-2.

## 5. Read-only MTDs and bulk dumps

With `orchard,register-mtd` (J2A's NAND node, [c7160558](https://github.com/Developerr86/linux/commit/c71605589)), the driver brings the bus up at probe and checks every package's parameters against
the measured geometry (it refuses anything else). It then registers 16 MTDs:
- `j2a-lane0..7` (normal view, 256 pages a block) and `j2a-lane0..7-slc` (128 pages);
- 8192 + 32 OOB bytes a page;
- no write or erase method and no `MTD_WRITEABLE`, so the MTD core returns -EROFS. Orchard's h2fmi, UBI and
  mtdblock stay off.

A stream mode (`stream LANE SLC FIRST N`, then `read()`) returns records of [status, ret, lane, slc] + 8224 raw bytes.
`bringup/tools/nandstream.py`:
- pipes them through busybox `nc` over the USB ECM link (device 169.254.77.2), binding the Mac to the gadget's
  interface (found by its MAC);
- runs at 1.2 MB/s for per-page commands and 5.9 MB/s for contiguous ones.

Session 2 dumped about 418 MB, which is everything the mount reads:
- the head of every superblock and pages 254-255 of every lane;
- the context blocks 978 and 330, the five kind-0x02 blocks and the three open blocks;
- 7 pages the harness asked for.

## 6. SwissPPNFTL on 8 KiB pages

**What the media holds:**
- **Heads.** 2005 user blocks (kind 0x01), 5 kind-0x02, 1 context (0x1f: block 978), 20 erased.
- **Native context.** 82 chunks: base 2, stats 2, block table 4, user sequences 8, read counts 2, and map 64
  (54 range records + 10 terminators). Orchard's native layout rounds every section to whole pages; at two chunks a
  page it predicts exactly this layout and the section tags (0/512 … 1536/496, 0/256, 0/1024, 1024/1008).
- **Map.** lpages = **7,812,516** (7,812,500 + 16 hidden); map batch 64.
- **Base.** The base names blocks 978 and 330. **330 is the previous context, already reused by iOS for newer user
  data.** Block 934 (role CONTEXT in the table) is reused too.
- **Footers.** 2/4/6/8/10 chunks: multiples of two, not four. `meta[1] >> 1 == chunks`, the 0xffff tail, and
  span + chunks = 4096 slots.

**The port** ([69c0f8af](https://github.com/Developerr86/linux/commit/69c0f8aff), +140/−88 on OrchardLinux/linux @30699238):
- `apple-sftl-core.c` makes chunks per page a runtime value (`lpp`). The page and OOB sizes come from the geometry.
- `apple-ppn.h` gives the provider `page_size`/`oob_size` (0 = the old 16 KiB). The geometry match includes them.
- `apple-sftl-account.c` adds `apple_sftl_native_context_tag_lpp()`, with lpp-sized sections. The old function is a
  wrapper for lpp 4.
- A named context block whose head is user data is skipped (`reused_names`) and stays reserved.
- New `sftl_32gb`:
  - layout: buses 2, caus 4, lanes 8, blocks 2048, pages 256, subblocks 2032;
  - VFL: vfl_pages 128, vfl_first 2032, bootstrap {2041};
  - map and disk: map_batch 64, disk_pages 7812500, lpages 7812516;
  - flags: hidden_tail_type2, degrade_remnants, lpp 2, reused_names, **writer false**.
- `apple_sftl_write` and VFL rotation refuse lpp ≠ 4 (-EROFS / -EOPNOTSUPP). The writer code is otherwise untouched.

**Userspace harness** (`bringup/sftl-port/`):
- It compiles Orchard's SFTL C with clang on macOS against small kernel-API shims.
- It serves pages from the dumps (`tools/storeidx.py`) and lists any page it lacks, which `nandstream.py rows` then
  fetches.
- Result: `apple_sftl_load` = 0 with 13,419 page reads and 26,519 map runs.
- **Logical page 0 is byte-identical to the LwVM header iOS reads from `/dev/rdisk0`.** Page 8192 holds the System
  partition's HFSX header (2.39 GiB).
- Data (from page 638976) is ciphertext: iOS encrypts it with the EMF key in the FMI's AES path (ADT
  `use-4k-aes-chain = 1`).

## 7. iOS's disk under Linux

The `nandsftl` kernel adds the port (the tree's files are byte-identical to the harness's), Orchard's SFTL block
frontend, `CONFIG_LWVM_PARTITION` and HFS+:
- **Provider.** `apple-h2fmi-ro` registers an `apple-sftl` provider with `read_page` only. Orchard's block driver
  makes a disk writable only with `program_page` and a writable map, so the disk is read-only twice over.
- **Load.** The SFTL loaded the live media in about 11 s ("incomplete metadata publication, read-only"): 7,812,500
  pages at sequence 413922062, newer than the dumps.
- **Partitions.** `applesftl0: LwVM: p1 p2`, with p1 2,505,100 KiB (System) and p2 28,460,660 KiB (Data). sysfs `ro`
  is 1 on all three.
- **System.** `mount -t hfsplus -o ro /dev/applesftl0p1` shows **iPhone OS 9.3.6, build 13G37**, 85 apps, 2.4 GB with
  179 MB free. The "not cleanly unmounted" warning is expected, because iOS was live when kloader ran.

## 8. Install (in progress)

Linux needs no NAND writer for an install, following the P105 model: iOS writes the root image into its own LwVM
partition, and Linux mounts it read-only through the SFTL with a tmpfs overlay.
- **Partition: done on 2026-12-02** (`bringup/ios-tools/PARTITION.md`). It uses `hfs_resize` + `gptfdisk` from
  `com.nyansatan.dualbootstuff` 1.0.7a (SHA-256 5709a3b9…, the package the P105 used), on iOS:
  1. `hfs_resize /private/var 20553781248`: 53 s, online; 7.76 GB used, 12.3 GB free afterwards.
  2. gptfdisk on `/dev/rdisk0s1`: table resized to 32 entries (gdisk's minimum; one 4 KiB sector), alignment 1.
     - Data recreated as 626281-5644293 (19.14 GiB), with its unique GUID and attribute bits 48/49 restored.
     - New `Linux` (8300): 5644294-7741445 = **exactly 8 GiB**.
  - The kext's emulated GPT ends at Data's old end (7741445), not at the media size.
  - The LwVM kext **rewrote the on-flash header at once** (both copies), and `/dev/disk0s1s3` appeared without a reboot.
  - Chunk map: System 1-77, Data 78-690, **Linux 691-946**. Every partition is contiguous and in order, so Linux's LwVM
    parser can register `applesftl0p3` directly, with no dm-linear.
- **Root.** omarchy-a's armv7h target (`system/build-armv7-builder`, `release.package`, `system/build-rootfs`).
  - On macOS it runs through Docker Desktop (QEMU `linux/arm/v7`) via `bringup/kit/podman-shim/podman`, which
    translates `image exists`, `import --arch/--variant`, `build --arch` and `--userns`.
  - The ext4 image is composed afterwards and written from iOS with `dd ibs=65536 obs=1048576 of=/dev/rdisk0s1s3`.

## 9. Omarchy A from flash (2026-12-02)

**Root.** omarchy-a's armv7h base and `release/public_root.build`, built by hand on macOS rather than with `orchard build`,
because the tool cannot build this board yet. The Arch Linux ARM builder runs `linux/arm/v7` under Docker Desktop's
QEMU through `bringup/kit/podman-shim/podman`. The result is 2.47 GB, 85,214 entries.

**Image.** `bringup/kit/omarchy-build/make-root-image.sh` uses Orchard's `boot/root-image` mke2fs settings, sized to the
partition:
- 2,097,152 blocks (8 GiB), with 2.72 GiB used in 7 ranges; e2fsck clean.
- Local additions: the BCM4330 firmware, `j2a-touch.service` (the J1 kit's z2-boot-j1, Restart=always) and root
  autologin on ttyGS0.
- `write-root.sh` streams the 7 used ranges to iOS's `dd ibs=65536 obs=1048576 seek=… of=/dev/rdisk0s1s3` at 7.2 MB/s,
  then reads each range back on the iPad and compares SHA-256.

**Startup.** `bringup/kit/initramfs-j2a/init`:
- Without `j2a.root=` it is the kit's busybox init.
- With it: rcS and the charging limit, wait for the device, mount ext4 `ro,noload` with tmpfs (40 %) and an overlay,
  move /dev /proc /sys, then switch_root to systemd. Any failure falls back to the kit's shell on ttyGS0.
- The `omarchy` kernel variant appends `j2a.root=/dev/applesftl0p3` with `CONFIG_CMDLINE_EXTEND`.
- It adds DRM with **simpledrm** on iBoot's scanout (apple-sgx is the mini's SGX543MP2, not this MP4), plus MEMCG, BPF,
  the namespaces, FUSE and ZRAM.

**The SFTL after iOS kept running.** The first Omarchy boot failed in the SFTL probe (-EBADMSG): iOS had saved new
checkpoints and moved data. A tracing kernel named the check, `sftl_check_context_remnant`.
- Block 1747, a context site in the new block table, already held GC-moved user data (kind 1, flag 1) written after the
  checkpoint, with its original user epoch (0x15ec at sequence 0x18bc7362).
- [f3f5ab07](https://github.com/Developerr86/linux/commit/f3f5ab072) accepts that epoch on the 32 GB layout, as Orchard already does for relocations.
- Fresh dumps (`tools/storeidx3.py`) then mount in the harness. **LwVM partition 3 is physical chunks 691-946, so its
  block k is SFTL page 691·8192 + k**, and its blocks equal the image.

**On the device** (the second boot):
- The SFTL loads in 15 s and reports `applesftl0: LwVM: p1 p2 p3`.
- /init mounts p3, systemd starts, and the serial console reads `Omarchy 6.12.0 (ttyGS0)` with root logged in.
- greetd, labwc, the Omarchy shell (quickshell), its keyboard and the touch service run, in 234 MB of RAM.
- The home screen appears about two minutes after the boot log.
- wlroots drives the output landscape (2048×1536). The touchscreen is portrait, so `wlr-randr --transform 270` makes the
  desktop upright (home button at the bottom), and taps land where touched: the app drawer opens.
- It is very slow: software rendering of 1536×2048 on two 1 GHz Cortex-A9s.
- `orchard-ssh` and `orchard-usb-network` fail: the static dropbear and busybox come only with Orchard's tools bundle.

## 10. Making the desktop usable (2026-12-02)

**Rotation in the kernel.** With wlroots turning the output, labwc spent 72 % of a core compositing (31 % unrotated):
pixman has no fast path for a turned composite.
- [f0019837](https://github.com/Developerr86/linux/commit/f0019837b) gives simpledrm an opt-in device-tree `rotation`
  (0/90/270). It presents the upright mode and turns each damage rectangle as it copies.
- [89eb7585](https://github.com/Developerr86/linux/commit/89eb75856) copies in 32×32 tiles.
- [5d670942](https://github.com/Developerr86/linux/commit/5d6709422) uses `rotation = <90>`. wlroots applies the inverse
  of an output transform, so its "270" is this 90.
- [1eb9f2e6](https://github.com/Developerr86/linux/commit/1eb9f2e64) gives simpledrm the framebuffer as a no-map
  reserved `memory-region`. Through `reg` alone, simpledrm treats it as I/O memory, and ARM's `_memcpy_toio` stores one
  byte at a time.
- Result: output 1536×2048, transform normal, labwc idle at 0 %, touch matching with no `wlr-randr`.

**Boot time** fell from 5 min 35 s to **1 min 16 s** (userspace 54 s):
- `omarchy-pacman-init` rebuilt pacman's keyring on every boot, 4 min 13 s of CPU. It is masked: the RAM overlay loses
  the keyring anyway, and pacman can't install to the read-only root.
- The ConditionNeedsUpdate units (ldconfig and others) ran every boot because `/etc/.updated` and `/var/.updated` never
  persist. The image stamps both with `/usr`'s mtime, as `systemd-update-done` does.

**Touch latency was the shell, not touch.** The digitizer's interrupts and labwc kept up; the Omarchy shell (quickshell,
Qt Quick software backend) did not. A few taps cost it about 15 s of CPU.
- **Animations.** `Commons/Style.qml` switches animations off for CPU-rendered machines only via `hyprctl -j getoption
  animations:enabled`. Under labwc, `hyprctl` is missing, so every animation is rasterised at 1536×2048. Forcing
  `reduceMotion` on (tested live in the RAM overlay) made the notification and control centres and Settings usable.
- **The image picker** (`omarchy-picker-process`):
  - it drops the software backend for llvmpipe;
  - while it starts and while it's open, it runs `qs ipc … picker ping` every 0.1–0.2 s. Each ping is a new Qt process
    using about 45 % CPU for a second or more.
- Smaller costs:
  - the brightness panel runs a Python status poll every 5 s;
  - the first input after idle starts a Python helper;
  - the missing `hyprctl` and `omarchy-audio-output-sink` fail on every call.
- **Stuck contact.** apple-z2 sometimes reads a bad frame header (`ea 0X …`) or no frame. A lost lift-off report left
  `BTN_TOUCH` down with no finger on the glass, and the control centre then ignored every touch until a good report
  arrived.

## 11. Since the import (2026-12-03 → 12-04): a faster, more usable desktop

OrchardLinux took the first round on 2026-12-02/03 ([linux#103](https://github.com/OrchardLinux/linux/pull/103),
[orchard#468](https://github.com/OrchardLinux/orchard/pull/468), [#473](https://github.com/OrchardLinux/orchard/pull/473)).
What follows was measured on the same 32 GB unit, booted from its own flash (root written from iOS), on
Developerr86/linux `j2a-bringup` and the image script in [`devices/j2a/bringup/kit/omarchy-build/`](../../devices/j2a/bringup/kit/omarchy-build/).
Dated details: [`devices/j2a/bringup/NOTES.md`](../../devices/j2a/bringup/NOTES.md).

| | 2026-12-02/03 | 2026-12-04 |
|---|---|---|
| Boot to the desktop | 5 min 35 s, then 1 min 10 s | **45-47 s** (kernel ~15 s + userspace ~31 s) |
| L2 cache (1 MiB PL310) | off (iBoot leaves it off) | **on**, tag/data latency <4 4 2>, prefetch |
| Memory latency 256 KiB / memcpy 256 KiB | 81-164 ns / 335-340 MB/s | **27.6 ns / 1522 MB/s** |
| Resolution | 1536×2048, or half size (zoom 2) to stay usable | **native 1536×2048** at scale 2 |
| Full-screen turned copy | 73.6 ms (23.4 ns/px) | **28.6 ms** (11.5 ns/px, NEON) |
| App drawer open | 9-10 s; then 2.2 s of shell CPU, first frame 2.4 s | **0.35-0.74 s** of shell CPU, first frame **0.6-1.0 s** |
| Shell start after login (IPC up) | 20-29 s | **5.7 s** (QML loader thread 9-16 s → 1.9 s) |
| Firefox first start (CPU in 75 s) | 70-76 s, 11 processes | **53-56 s**, 7 processes, ~280 MiB less; 38-44 s once its files are cached |
| Idle | 42-58 % (measuring boot), program starts 12/s | **~one screen update a minute**; 4.3 starts/s, then storms removed |
| Buttons | none reached Linux | Home, Power, volume, side switch |
| Wi-Fi | listed networks | **joins WPA2 and reaches the internet** from Settings |
| Battery | unknown | gauge (bq27540 over HDQ): %, V, A, °C, cycles |
| Rotation | fixed portrait | **all four orientations** from the accelerometer; side switch = rotation lock |

### Kernel (Developerr86/linux `j2a-bringup`)
- **L2 cache on.** The 1 MiB PL310 was off (CTRL 0, latencies 0x777) and J1's tree had no node.
  [ac1edee6](https://github.com/Developerr86/linux/commit/ac1edee66) adds the P105's node with the A5X's ADT values;
  at the ADT's <2 2 1> RAM latency the SFTL's checks caught corrupt reads (-EBADMSG), and <3 3 1> hung the kernel.
  [220fd381](https://github.com/Developerr86/linux/commit/220fd3810)/[917df3e2](https://github.com/Developerr86/linux/commit/917df3e20)
  settle on **<4 4 2>**: bench/memstress.c (2 threads × 120 s, 16 MiB written, copied and verified) 166 passes,
  0 errors. Latency 64 KiB 15.8 ns, 256 KiB 27.6, 1 MiB 39.2 (from 81-164 off); data and instruction prefetch
  ([c8f9cab9](https://github.com/Developerr86/linux/commit/c8f9cab9e)) cost nothing measurable and match the ADT.
- **NEON turned copy** ([d90efddd](https://github.com/Developerr86/linux/commit/d90efddd0)): simpledrm transposes
  4×4 blocks with VTRN for the rotation-90 tiles; checked against the scalar path on 2000 random tiles (0 wrong
  pixels). Full-screen copy 73.6 → 28.6 ms.
- **Buttons** ([59cc455a](https://github.com/Developerr86/linux/commit/59cc455a1)): gpio-keys from the ADT's
  `/buttons` (Home, Hold, volume) and the side switch. Every press arrived (overlaps
  [linux#152](https://github.com/OrchardLinux/linux/pull/152)).
- **Rotation** ([65192f2c](https://github.com/Developerr86/linux/commit/65192f2c4)): simpledrm offers a turned
  scanout in its own shape too (2048×1536, copied unturned) and a `flip` that turns either mode 180° and reverses the
  scanout in place. Turning the output in labwc instead cost pixman ~3× per frame (2.5 s of labwc CPU for the turn,
  0.3 s per full frame afterwards). The accelerometer node
  ([4e69753e](https://github.com/Developerr86/linux/commit/4e69753e0)) is the same as
  [linux#137](https://github.com/OrchardLinux/linux/pull/137), merged meanwhile from @alistairreay.
- **GPU groundwork** (parked): the A5's `apple-sgx` powers the SGX543MP4 (4 cores, rev 1.2.2) and boots Apple's
  microkernel; its 2D engine filled 64×64 in 617 µs. As a display copy it gave no felt gain (the copy was ~7 % of a
  core), so it stays off.

### Image (Omarchy A, armv7h)
All tried live first (RAM overlay), then built into the image by `make-root-image.sh`.
- **Boot:** omarchy-pacman-init masked (4 min of keyring CPU each boot on a read-only root); ConditionNeedsUpdate
  stamps; tmpfiles-clean, udiskie and udisks2 off (no USB storage); a seeded first login.
- **Process storms** from a measuring boot (9,899 execs in 17.5 min): the battery panel ran a 0.54 s status script
  every second (2,701 runs), Menu.qml re-ran every guard in a login shell per reload, the picker pinged with a new Qt
  process every 0.1 s, auto-brightness started Python per query. All bounded or answered without a process.
- **The drawer in one piece** (`j2a-shell/drawer-fast.py`): it laid itself out from its unmapped window (0, then
  part, then full size: 3-4 rebuilds of every page per open). It now lays out from the screen, is opaque below the
  bar (labwc culls what's under it), shows complete in its first frame and unmaps at once. The wallpaper's window is
  opaque too (labwc −20 % per full-screen frame).
- **The shell's QML compiled ahead** (`qs-unitcache/`): Qt's disk cache refused Quickshell's `qs:@` URLs, so 111 core
  files were recompiled at every start. A 30 KB preload registers Qt's unit-cache hook and serves `qmlcachegen` units
  built with the image (225 files, exact mtime match, otherwise Qt compiles as before): 187 served, 0 compiled.
- **Firefox defaults** (`j2a-firefox/`, AutoConfig `defaultPref`, user-changeable): no Fission, no preallocated
  process, memory cache only, no telemetry/studies/Pocket/sponsored feeds/local AI, no speculative connections,
  accessibility off; plus a never-browsed starter profile with its startup cache.
- **Rotation** (`j2a-rotate/`): omarchy-a's rotation daemon picks simpledrm's mode and flip instead of a labwc
  transform, and turns touch with a libinput calibration matrix (`labwc --reconfigure`). The lock screen's hidden
  wallpaper copy decoded the WebP again on every turn (5.5 s of CPU); it and the lock view now share one square
  decode (0.4 s of shell CPU per turn). The side switch sets omarchy's rotation lock (as iOS's "Lock Rotation");
  `~/.config/omarchy/side-switch` = `mute` gives it back to the mute.
- **Usability:** Home as on iOS (one press home, two the overview), a bottom swipe of any length opens the drawer,
  Power goes dark without a PIN, the Wi-Fi password prompt keeps focus while the list refreshes, Settings' Wi-Fi page
  no longer rebuilds every row per scan (Settings 40-80 s → ~2 s), brightness seeded at 40 % (full brightness costs
  ~1.5 A, the heat that was blamed on the SoC).

## Open

The iPad is usable for light work now, but most of the hardware and the speed work are still in progress:
- **GPU:** the most important. The kernel side runs (power, Apple's microkernel, a render node), but there is no
  SGX (Series5XT) userspace driver: GLES2 through Mesa has to be written. It would help the shell (Qt Quick) and
  video, not Firefox (WebRender needs GLES 3) or GTK 4.
- **Sound:** the CS42L63 plays and records on @alistairreay's unit; not yet on this image (no PipeWire in the session).
- **Camera:** H4ISP capture shown by [linux#140](https://github.com/OrchardLinux/linux/pull/140); not on this image.
- **Bluetooth:** BCM4330B1 patchram from iOS scans BLE on @alistairreay's unit; needs the recipe and an image path here.
- **Writing the flash:** the NAND driver and SFTL read only; the root is written from iOS and runs read-only with a
  RAM overlay, so nothing persists across boots. A writer for 8 KiB pages is not started.
- **Performance and battery:** Firefox is still slow (software WebRender on two A9 cores, ~40 s of CPU to start);
  GPU idle power (runtime PM), the SoC die sensor, the USB charge grant, suspend.
- **Upstreaming:** the kernel changes above as OrchardLinux/linux PRs; the shell and image changes as omarchy-a PRs;
  the 8 KiB SFTL port and the NAND driver into `mtd-apple-h2fmi`.
- Orchard's own clang kernel build has not booted on J2A (the loader's hooks are GCC 11.4's).
