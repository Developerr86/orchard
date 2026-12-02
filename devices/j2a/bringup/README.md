# J2A bring-up kit

The host side of the iPad3,3 bring-up (see [docs/bring-up/j2a.md](../../../docs/bring-up/j2a.md)). The dated lab
notes, with every hash and command, are in [NOTES.md](NOTES.md).

The kernel side lives where Orchard keeps kernels: the `j2a-bringup` branch of
[Developerr86/linux](https://github.com/Developerr86/linux/commits/j2a-bringup). It is five commits on OrchardLinux/linux
`armv7` @30699238 (the commit `kernel/upstream-armv7.lock` names):
1. `ARM: dts: apple: j1: Invert the touchscreen's Y axis`;
2. `ARM: dts: apple: Add the iPad 3 (GSM) (J2A)`;
3. `misc: Add a read-only driver for the S5L8945X H2FMI / PPN NAND`;
4. `mtd: apple-sftl: Support 8 KiB pages and the 32 GB PPN layout`;
5. `ARM: dts: apple: j2a: Add the NAND for the read-only driver`.

Device-specific data (calibration, MAC addresses, partition UUIDs, NAND dumps) and Apple firmware are **not** included
anywhere. The scripts read them from the unit or the IPSW at build time.

## Layout

The layout is the same as the case folder the scripts were written in. Relative paths assume it: `kit/` is a checkout
of [cascadia-j1-boot](https://github.com/stephencox/cascadia-j1-boot) @d13af18 with these files added.

| Path | What |
|---|---|
| `kit/scripts/build-kernel-j2a.sh` | builds the Developerr86/linux `j2a-bringup` kernel in the kit's GCC 11.4 image, with the tree's own `s5l8945x-j2a.dtb`; `VARIANT=nandsftl` adds the read-only NAND stack |
| `kit/scripts/build-initramfs-j2a.sh` | the kit's initramfs with the unit's own board files |
| `kit/scripts/boot-j2a.sh` | macOS boot: kloader, iBSS, iBEC, staging, `go`; hash and device checks |
| `kit/cascadia/trx-add-nvram.py` | puts the unit's Wi-Fi MAC into the BCM4330 trx |
| `kit/podman-shim/podman` | `podman` on Docker Desktop (armv7 under QEMU), used for the hand-built armv7h root |
| `tools/build-bootchain.sh` | macOS port of the kit's boot-chain builder (needs the kit's `ibss-sites.py`, Cascadia's `img3pack.py` and iBoot32Patcher @77ab155) |
| `tools/patch-ibec-rawgo.py` | the kit's raw-go patcher, with fixed bytes (no arm-none-eabi on macOS) and J2A accepted |
| `tools/img3adt.py` | IMG3 decrypt (keys from tihmstar/fwkeydb) and ADT dump |
| `tools/rzip.py` | single files out of a remote IPSW, by HTTP range |
| `tools/ser.py` | non-interactive commands over the ACM shell |
| `tools/nandro.py` | drives `/dev/h2fmi-ro` commands |
| `tools/nandstream.py`, `nandrec.py` | bulk read-only dumps over USB ECM, and their record format |
| `tools/sftl_vfl.py` | offline VFL parse with Orchard's checks |
| `tools/storeidx.py` | indexes dumps for the SFTL harness |
| `probe/` | the iOS-side read-only IORegistry probe (`nandprobe.c`) and `rawprop.c` |
| `sftl-port/` | userspace harness: the SFTL C against kernel-API shims, fed by dumps |
| `ios-tools/PARTITION.md`, `gpt-edit.script` | the 8 GiB LwVM partition, as planned and as done on 2026-12-02 |

## Reproduce

1. **Boot chain.** Decrypt iBSS/iBEC (`tools/img3adt.py decrypt`), then run `tools/build-bootchain.sh j2a`.
2. **Kernel.** In the kit: `docker build -t j1-kit-build docker`, `scripts/build-initramfs-j2a.sh`, then
   `VARIANT=nandsftl scripts/build-kernel-j2a.sh`. It clones Developerr86/linux `j2a-bringup` into a Docker volume,
   because macOS's filesystem is case-insensitive.
3. **Boot.** `STAGING=build/j2a-nandsftl-staging.bin scripts/boot-j2a.sh`, then tap the top button once.
4. **Harness.** Copy `drivers/mtd/apple-sftl-{core,account,reclaim,vfl}.c`, `apple-sftl*.h` and
   `include/linux/mtd/apple-ppn*.h` from the `j2a-bringup` tree into `sftl-port/src/`. Add the kernel's `lib/rbtree.c`
   and `include/linux/rbtree*.h` to `shim/`, then run `./build.sh`.

## Provenance and licences

- The boot scripts port cascadia-j1-boot (stephencox, GPL-2.0).
- The kernel commits carry their own provenance notes: the NAND driver is based on Orchard's `mtd-apple-h2fmi.c`, and
  the device tree includes OrchardLinux/linux's `s5l8945x-j1.dts`.
- These builds are hand-run, not `orchard build`. Orchard's tool cannot build this board yet (no J2A support, and the
  J1 loader's decompressor hooks hold only for GCC 11.4), so this is an experimental bring-up record.
