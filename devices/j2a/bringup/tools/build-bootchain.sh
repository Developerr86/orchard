#!/bin/zsh
# Port of cascadia-j1-boot scripts/build-bootchain.sh (stephencox, GPL-2.0) to macOS, for J1 or J2A.
# Input: the decrypted iBSS/iBEC in ../ipsw/<board>/ (made with img3adt.py decrypt and the fwkeydb keys).
# Output: ../boot/<board>/iBSS.<board>.patched and iBEC.<board>.rawgo.plain.dfu.
# Does not talk to the iPad.
#   tools/build-bootchain.sh j2a   [PATCHER=/path/to/iBoot32Patcher]
set -euo pipefail
B=${1:?board: j1 or j2a}
HERE=${0:A:h}; CASE=${HERE:h}
PATCHER=${PATCHER:?set PATCHER to an iBoot32Patcher built from iH8sn0w/iBoot32Patcher@77ab155}
IN=$CASE/ipsw/$B; OUT=$CASE/boot/$B; mkdir -p $OUT/work
PY="python3"   # needs capstone; run without -I so the user site-packages are visible

sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

echo "==> signature patch (iBoot32Patcher finds verify_shsh)"
$PATCHER $IN/iBSS.$B.RELEASE.dec $OUT/iBSS.$B.patched -b "cs_enforcement_disable=1 debug=0x14"
$PATCHER $IN/iBEC.$B.RELEASE.dec $OUT/work/iBEC.$B.patched -b "cs_enforcement_disable=1 debug=0x14"

echo "==> iBSS load site (kept: it has to keep waiting on USB)"
$PY $HERE/ibss-sites.py $OUT/iBSS.$B.patched

echo "==> raw go (iBEC file 0x119e, and the jump helper's teardown)"
$PY $HERE/patch-ibec-rawgo.py $OUT/work/iBEC.$B.patched $OUT/work/iBEC.$B.rawgo

echo "==> plaintext IMG3, no KBAG"
$PY $HERE/img3pack.py $IN/iBEC.$B.RELEASE.dfu $OUT/work/iBEC.$B.rawgo $OUT/iBEC.$B.rawgo.plain.dfu

echo "==> sha256"
for f in $IN/iBSS.$B.RELEASE.dec $IN/iBEC.$B.RELEASE.dec $OUT/iBSS.$B.patched $OUT/work/iBEC.$B.patched $OUT/work/iBEC.$B.rawgo $OUT/iBEC.$B.rawgo.plain.dfu; do
  echo "$(sha $f)  ${f:t}"
done | tee $OUT/SHA256SUMS
