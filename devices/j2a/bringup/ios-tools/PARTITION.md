# iPad3,3: an 8 GiB Linux partition from iOS (done 2026-12-02)

This follows Orchard's P105 procedure (docs/bring-up/p105-16gb.md, "A Linux partition from iOS"). It uses the same
package: `com.nyansatan.dualbootstuff` 1.0.7a, `.deb` SHA-256
5709a3b954cd330cf9b7b02900dcddcab2ca038f9fac75cdf385609fdc829c8c (nyansatan.github.io/apt; it matches the P105 record).
- `hfs_resize` bef9b9a4…, Mach-O armv7.
- `gptfdisk` (gdisk) e2b225a8…, Mach-O armv7.

iOS does every NAND write. Linux has no writer for this flash. The user approved the partition on 2026-12-02 and said
nothing on the iPad needs backing up (a clean restore to 9.3.6 is the fallback).

## Layout (from device/lwvm-lba0.bin)
- Media 32,000,000,000 bytes; LwVM chunks of 32 MiB; 953 whole chunks inside the media.
- Physical chunk 0 is the header, 1-77 System, 78-946 Data (contiguous), 947-952 free.
- In 4096-byte GPT sectors (the LwVM kext's emulated GPT on /dev/rdisk0s1): System 6..626280, Data 626281..7741445
  (27.142 GiB), Data attributes bits 48+49 (0x3000000000000).
- Constraint: 1 + 77 + Data chunks + 256 (8 GiB Linux) ≤ 953, so Data keeps 619 chunks.

| Entry | First | Last | Sectors | Size | Type | Notes |
|---|---|---|---|---|---|---|
| 1 System | 6 | 626280 | | 2.389 GiB | AF00 | unchanged |
| 2 Data | 626281 | **5697128** | 5,070,848 | 19.344 GiB | AF00 | recreated: same unique GUID, attribute bits 48 and 49 |
| 3 Linux | **5697129** | **7794280** | 2,097,152 | **8.000 GiB** | 8300 | name `Linux`, no attributes |

- The virtual end is (7794280+1)*4096 = 31,925,374,976 ≤ 32,000,000,000. Cascadia measured that a header past the media limit hangs iOS.
- The freed chunks are 697-952 (256, contiguous), so the new partition should land in one run and Linux's LwVM parser can
  register it directly. If the kext scatters it instead, the P105 dm-linear table is the fallback.

## Steps (iPad in jailbroken iOS, on the cable, `ssh ipad3`)
0. **Read-only record.** Copy both tools to /tmp. Then save:
   - `df /private/var`;
   - both LwVM header copies (`dd if=/dev/rdisk0 bs=4096 count=1` and `skip=8191`, the copy at the end of chunk 0);
   - `gptfdisk -l`-style listings (`p`, `i` 2, `q`): this reads Data's unique GUID exactly as gdisk prints it.
   All of it goes to the Mac (`ios-tools/before/`).
1. **Shrink the filesystem:** `/tmp/hfs_resize /private/var 20770193408`. Online, as on the P105, and iOS keeps running.
   Check with `df` that it worked, and that used space leaves room.
2. **Rewrite the emulated GPT** with `gptfdisk /dev/rdisk0s1`, scripted:
   - `x` `l` `1` `m`: alignment 1, so the exact sectors are kept;
   - `d` `2`, then `n` `2` `626281` `5697128` `AF00`;
   - `x` `c` `2` `<Data GUID>`, then `a` `2` `48` `49` and Enter, then `m`;
   - `n` `3` `5697129` `7794280` `8300`, then `c` `3` `Linux`;
   - `p` to check against the table above, then `w` `Y`.
3. **Clean reboot** (`reboot`). The kext writes the real LwVM header at the clean shutdown. Re-jailbreak afterwards.
4. **Check.** Confirm that `/dev/disk0s1s3` exists, save both header copies again (`ios-tools/after/`), and check that the
   map has partition 3 on chunks 697-952 in order.
5. **Later:** `dd ibs=65536 obs=1048576 of=/dev/rdisk0s1s3` from the Mac over usbmux SSH, then read it back with
   `dd | openssl dgst -sha256`.

## Done: 2026-12-02 15:43–15:50 (log files in ios-tools/before, ios-tools/after-write)

**Before.** Both LwVM header copies were identical and unchanged since the morning (sha256 23f10beb…). `/private/var` used 7.76 GB.

**Correction to the plan.** The kext's emulated GPT disk is only 7,741,451 sectors, with the last usable sector 7741445 (where
Data used to end), not the 32 GB media. So the Linux partition takes the top 8 GiB of the existing extent:

| Entry | First | Last | Sectors | Size |
|---|---|---|---|---|
| 1 System | 6 | 626280 | 626,275 | 2.389 GiB (unchanged) |
| 2 Data | 626281 | 5644293 | 5,018,013 | 19.14 GiB, GUID FEB48D7F-8EC7-4446-B028-2DB942F7E9FC, attributes 0x0003000000000000 |
| 3 Linux | 5644294 | 7741445 | 2,097,152 | 8.000 GiB, type 8300 (0FC63DAF-…), GUID 787AF8E3-… |

**gdisk details.** Expert `s` takes at least 32 entries; with 4 KiB sectors those fill one sector. The edit is in
`gpt-edit.script`: `x l 1 s 32 m`, `d 2`, `n 2 … AF00`, `c 2 Data`, `x c 2 <GUID>`, `a 2 48 49`, `m`, `n 3 … 8300`, `c 3 Linux`. It was
dry-run with a final `q` and checked before the run with `w Y`.

**Steps.**
1. `hfs_resize /private/var 20553781248` (15:45:14–15:46:07, exit 0). df: 20,072,052 KiB total, 7.76 GB used, 12.3 GB free.
2. gptfdisk write: "The operation has completed successfully".
   - The re-read shows 3 entries.
   - `/dev/disk0s1s3` and `/dev/rdisk0s1s3` appeared at once, and /private/var stayed mounted.

**The LwVM header was rewritten at once**, without waiting for a shutdown. Both copies are identical (c88ba6e0…) and hold 3 partitions:
- chunk map: System 1-77, **Data 78-690 (613), Linux 691-946 (256)**, free 947-952;
- every partition's chunks are contiguous and in partition-relative order, so Linux's LwVM parser can add `applesftl0p3`
  directly, without dm-linear.

**Restart:** checked; see below.

**Restart checked (2026-12-02 15:59:38 boot):** iOS booted normally and the user re-jailbroke it. /private/var is mounted (20,072,052 KiB, 12.3 GB free; iOS Settings shows about 11 GB available), `/dev/rdisk0s1s3` is present, and both LwVM header copies are byte-identical to the 15:50 write (ios-tools/after-reboot).
