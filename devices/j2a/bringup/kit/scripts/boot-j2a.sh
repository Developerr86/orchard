#!/bin/zsh
# macOS port of the kit's boot.sh, for the iPad3,3 (J2A). Starts Linux from the jailbroken iOS 9.3.6.
# Nothing is written to the NAND: Linux runs from RAM. Holding power + home goes back to iOS, which then
# needs the jailbreak again (semi-tethered).
#
#   scripts/boot-j2a.sh            (iPad in jailbroken iOS, on the charger, `ssh ipad3` working)
#
# 1. copies kloader and the patched iBSS to iOS (ssh ipad3) and runs kloader;
# 2. the iPad goes dark: TAP THE TOP BUTTON ONCE (do not hold it); the iBSS comes up as DFU (05ac:1227);
# 3. sends the raw-go iBEC, waits for Recovery, sets loadaddr, uploads build/j2a-staging.bin, `go`.
# Linux's gadget is 0525:a4aa a few seconds later: a CDC ACM port (/dev/cu.usbmodem*) with a root shell,
# and a CDC ECM network interface. If the iPad is already in DFU this starts at step 3, and if this iBEC
# is already up (Recovery), at the upload.
set -euo pipefail
ROOT=${0:A:h:h}; CASE=${ROOT:h}
IREC=${IRECOVERY:-irecovery}
IBSS=$CASE/boot/j2a/iBSS.j2a.patched
IBEC=$CASE/boot/j2a/iBEC.j2a.rawgo.plain.dfu
STAGING=${STAGING:-$ROOT/build/j2a-staging.bin}   # STAGING=build/j2a-nandprobe-staging.bin: read-only NAND probe
KLOADER=$ROOT/build/dl/kloader
# Over USB instead of Wi-Fi: run `iproxy 2222 22`, then
#   IPAD3_SSH_OPTS="-o HostName=127.0.0.1 -o Port=2222 -o HostKeyAlias=<your-ipad-hostname>.local" scripts/boot-j2a.sh
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=2 -o ServerAliveCountMax=3 ${=IPAD3_SSH_OPTS:-} ipad3)

fail() { echo "error: $*" >&2; exit 1; }
want() {  # want FILE SUMSFILE NAME
  local w=$(awk -v n=$3 '$2==n{print $1}' $2) g=$(shasum -a 256 $1 | cut -d' ' -f1)
  [[ -n $w && $w == $g ]] || fail "$1: sha256 $g, want $w"; echo "  sha256 ok  $3"; }
want $IBSS $CASE/boot/j2a/SHA256SUMS iBSS.j2a.patched
want $IBEC $CASE/boot/j2a/SHA256SUMS iBEC.j2a.rawgo.plain.dfu
SUMS=${SUMS:-$ROOT/build/${${STAGING:t}%-staging.bin}-SHA256SUMS}   # j2a-staging.bin -> j2a-SHA256SUMS
want $STAGING $SUMS ${STAGING:t}
want $KLOADER $ROOT/SHA256SUMS kloader

field() { print -r -- "$1" | awk -F: -v k=$2 '$1==k{gsub(/^[ \t]+|[ \t]+$/,"",$2);print $2;exit}'; }
mode_is() {  # this iPad (A5X, board 0x04) in MODE
  local q; q=$($IREC -q 2>/dev/null) || return 1
  local cpid=$(field "$q" CPID) bdid=$(field "$q" BDID)
  [[ $(field "$q" MODE) == $1 && -n $cpid && -n $bdid ]] && (( cpid == 0x8945 && bdid == 0x04 ))
}
wait_mode() { for i in {1..$2}; do mode_is $1 && return 0; sleep 1; done; return 1; }
linux_up() { ioreg -p IOUSB -l -w0 | grep -q '"idProduct" = 42154' && ioreg -p IOUSB -l -w0 | grep -q '"idVendor" = 1317'; }

linux_up && { echo "Linux is already up on USB."; exit 0; }

if mode_is Recovery; then
  echo "Recovery already: assuming it is this iBEC"
elif ! mode_is DFU; then
  model=$($SSH 'sysctl -n hw.machine') || fail "ssh ipad3 failed (jailbroken iOS up? network?)"
  build=$($SSH 'sysctl -n kern.osversion')
  [[ $model == iPad3,3 && $build == 13G37 ]] || fail "this is $model $build, not iPad3,3 13G37"
  $SSH 'rm -f /tmp/kloader /tmp/pwnediBSS; cat > /tmp/kloader; chmod 755 /tmp/kloader' < $KLOADER
  $SSH 'cat > /tmp/pwnediBSS' < $IBSS
  echo "$(date +%T) kloader (the iPad will go dark)"
  $SSH '/tmp/kloader /tmp/pwnediBSS' || true
  echo "$(date +%T) TAP THE TOP BUTTON ONCE. Do not hold it."
  wait_mode DFU 180 || fail "no DFU. Tap the top button once, then run this again."
fi

if mode_is DFU; then
  echo "$(date +%T) iBEC"
  $IREC -f $IBEC
  wait_mode Recovery 30 || fail "iBEC did not come up as Recovery"
fi
echo "$(date +%T) staging"
$IREC -c "setenv auto-boot false"
$IREC -c "setenv loadaddr 0x80000000"
$IREC -f $STAGING
echo "$(date +%T) go"
$IREC -c go || true
for i in {1..45}; do
  if linux_up; then
    typeset -a ports; for j in {1..10}; do ports=(/dev/cu.usbmodem*(N)); (( $#ports )) && break; sleep 1; done
    echo "$(date +%T) Linux is up (0525:a4aa). Shell: screen ${ports[1]:-/dev/cu.usbmodem*} 115200"
    exit 0
  fi
  sleep 1
done
fail "no 0525:a4aa after 45 s: check the battery, then photograph the last lines on the panel"
