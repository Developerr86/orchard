# iPad 3 (GSM), J2A

iPad3,3, A5X (S5L8945X), board 0x04. It is the GSM sibling of the [J1](../j1/README.md): the same SoC and the
same peripherals, plus a baseband that Linux leaves unclaimed. The 32 GB unit used here has a different NAND from
both J1 kits and the P105: four Hynix PPN 1.6 packages, CE0 and CE1 on both buses, and **8 KiB pages**.

The full write-up is [docs/bring-up/j2a.md](../../docs/bring-up/j2a.md). The kernel side (device trees, read-only
NAND driver, SFTL on 8 KiB pages) is the `j2a-bringup` branch of [Developerr86/linux](https://github.com/Developerr86/linux/commits/j2a-bringup); the boot scripts, host
tools and the dated lab notes are in [`bringup/`](bringup/README.md).

## What ran (2026-12-02, one unit, from RAM)

| Feature | Seen | Needs / notes |
|---|---|---|
| USB serial (`ttyGS0`) | root shell about 3 s after `go` | `earlycon=j1fb`, as on J1 |
| USB network (CDC ECM) | bulk NAND dumps at up to 5.9 MB/s | 169.254/16 link-local on both ends |
| Display | simplefb 2048×1536×32, fbcon rotated to portrait | iBEC teardown NOPed (J1 kit patch) |
| Backlight | PMU WLED 1669/2047, on | |
| Touch | Z2 firmware and the unit's calibration; corners and drag verified | `touchscreen-inverted-y` in the J2A tree (J1's lacks it) |
| Wi-Fi | BCM4330 detected, firmware loaded, `wlan0` up | association not tried yet |
| Charging | PMU input limit 0x02 → 0x4a by the kit's `charge-up` | |
| SMP | both Cortex-A9 cores | no `maxcpus=1` needed |
| NAND read | read-only driver; 16 read-only MTDs | [misc: apple-h2fmi-ro](https://github.com/Developerr86/linux/commit/4d6a65f4e) |
| Storage read | iOS's disk as read-only `applesftl0`, LwVM p1/p2; System HFSX mounts and reads 9.3.6 / 13G37 | SFTL ported to 8 KiB pages ([mtd: apple-sftl](https://github.com/Developerr86/linux/commit/69c0f8aff)) |
| Storage write | none (by design) | the install writes from iOS, as on the P105 |

## Boot

As on J1 (jailbreak + kDFU), from iOS 9.3.6 13G37:
1. Run kloader with the J2A iBSS (verify_shsh patched).
2. Tap the top button once.
3. Send the J2A iBEC (verify_shsh, raw-go at 0x119e, teardown NOPs at 0x1d8b0).
4. `setenv loadaddr 0x80000000`, send the J1 kit's loader with the zImage (GCC 11.4) and the J2A DTB appended, then `go`.

`bringup/kit/scripts/boot-j2a.sh` does all of it from macOS. The jailbreak is semi-tethered, so returning to iOS
(power + home) means re-jailbreaking.

## NAND facts (measured)

- Each package answers `"PPN" 01 00 06`. Parameters: 2 CAUs, cau_bits 3, 2048 blocks (11 bits), 256 pages (8 bits),
  128 SLC pages, raw page 8224 (2 × (1024 + 16 + 3072)).
- Row = page | block << 8 | CAU << 19; the SLC view sets bit 22. Lane = bus + 2·(2·CE + CAU).
- iBEC leaves both buses in SDR (FMC_ON 1). The driver resets the packages and runs them at IF_CTRL 0x23210.
- VFL: block 2041, SLC page 0, all 8 lanes; 2032 superblocks. Native context: 82 chunks; lpages 7,812,516
  (7,812,500 + 16 hidden).
- iOS reuses a named previous context block for user data. The 8 KiB SFTL geometry allows for it.
