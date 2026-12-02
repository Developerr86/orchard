#!/bin/zsh
# Write the Omarchy root image's allocated blocks into the iPad3,3's LwVM partition 3 from iOS, then read every
# range back on the iPad and compare SHA-256. As Orchard's installer, only the allocated blocks are written (the
# map's 7 ranges, 2.72 GiB); free ext4 blocks keep whatever was there. iOS does the NAND writes; as on the P105,
# `dd ibs=65536 obs=1048576` into the raw device (every range starts on a 1 MiB boundary).
#
#   kit/omarchy-build/write-root.sh check      read-only: identify the partition, hash the image's ranges
#   kit/omarchy-build/write-root.sh write      write the ranges, then verify them
#   kit/omarchy-build/write-root.sh verify     read back and compare only
# SSH over USB: run `iproxy 2222 22` first, or set IPAD3_SSH_OPTS="" to use Wi-Fi.
set -euo pipefail
HERE=${0:A:h}; cd $HERE
MODE=${1:-check}
DEV=/dev/rdisk0s1s3
VOL=omarchy-j2a-stage
if [[ -v IPAD3_SSH_OPTS ]]; then
  opts=(${=IPAD3_SSH_OPTS})
else      # USB (iproxy 2222 22), host key still checked against the iPad's known key
  opts=(-o HostName=127.0.0.1 -o Port=2222 -o HostKeyAlias=$(ssh -G ipad3 2>/dev/null | awk '$1=="hostname"{print $2}'))
fi
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=5 -o ServerAliveCountMax=12 "${opts[@]}" ipad3)
MAP=omarchy-j2a-root.map.json
want=$(cut -d' ' -f1 omarchy-j2a-root.img.sha256)

ranges=("${(@f)$(python3 -I -c "
import json; m = json.load(open('$MAP')); assert m['block_size'] == 4096 and m['blocks'] == 2097152
for s, n in m['ranges']: assert s % 256 == 0; print(s, n)")}")
echo "image ${want[1,16]}…: ${#ranges} ranges"

# 1. The partition must be the one made on 2026-12-02: entry 3 'Linux', 2097152 sectors, not mounted.
"${SSH[@]}" "sysctl -n hw.machine kern.osversion; mount | grep -c 'disk0s1s3' || true" | tee /tmp/j2a-ios.txt
[[ $(sed -n 1p /tmp/j2a-ios.txt) == iPad3,3 && $(sed -n 2p /tmp/j2a-ios.txt) == 13G37 && $(sed -n 3p /tmp/j2a-ios.txt) == 0 ]] ||
  { echo "not the iPad3,3 on 13G37, or disk0s1s3 is mounted"; exit 1; }
# gptfdisk (dualbootstuff 1.0.7a, e2b225a8…) for a read-only look at the emulated GPT; /tmp is gone after a restart.
GPT=$HERE/../../ios-tools/extract/usr/bin/gptfdisk
[[ $(shasum -a 256 $GPT | cut -d' ' -f1) == e2b225a8940ad629ab507171342ecb1caed72cfe2fea502066a0eafc8e2cd9bf ]] || { echo "gptfdisk hash"; exit 1; }
"${SSH[@]}" "test -x /tmp/gptfdisk || { cat > /tmp/gptfdisk && chmod 755 /tmp/gptfdisk; }" < $GPT
listing=$("${SSH[@]}" "printf 'i\n3\nq\n' | /tmp/gptfdisk /dev/rdisk0s1" 2>&1) || { echo "gptfdisk failed: $listing"; exit 1; }
print -r -- "$listing" | grep -E "^(First|Last) sector|^Partition size|^Partition name|GUID code" | sed 's/^/  /'
print -r -- "$listing" | grep -q "^Partition size: 2097152 sectors" && print -r -- "$listing" | grep -q "^Partition name: 'Linux'" &&
  print -r -- "$listing" | grep -q "^First sector: 5644294 " || { echo "partition 3 is not the 8 GiB 'Linux' entry"; exit 1; }

# 2. The image's ranges, hashed where the image lives (the Docker volume).
docker run --rm -v $VOL:/work alpine:3.20 sh -c "
  for r in $(print -r -- ${(j: :)${ranges// /:}}); do s=\${r%:*}; n=\${r#*:}
    printf '%s %s %s\n' \$s \$n \$(dd if=/work/root.img bs=4096 skip=\$s count=\$n 2>/dev/null | sha256sum | cut -c1-64)
  done" > /tmp/j2a-ranges.txt
cat /tmp/j2a-ranges.txt | sed 's/^/  range /'
[[ $MODE == check ]] && { echo "check done: nothing written"; exit 0; }

if [[ $MODE == write ]]; then
  for r in $ranges; do s=${r% *}; n=${r#* }
    echo "$(date +%T) writing range at block $s, $n blocks ($((n * 4096 / 1048576)) MiB)"
    docker run --rm -v $VOL:/work alpine:3.20 dd if=/work/root.img bs=4096 skip=$s count=$n 2>/dev/null |
      "${SSH[@]}" "dd ibs=65536 obs=1048576 seek=$((s / 256)) of=$DEV 2>&1 | tail -1"
  done
  "${SSH[@]}" sync
fi

# 3. Read back on the iPad, range by range, and compare.
bad=0
while read s n h; do
  got=$("${SSH[@]}" -n "dd if=$DEV bs=1048576 skip=$((s / 256)) count=$(( (n + 255) / 256 )) 2>/dev/null | head -c $((n * 4096)) | openssl dgst -sha256 | sed 's/.*= //'")
  if [[ $got == $h ]]; then echo "  ok   block $s +$n"; else echo "  DIFF block $s +$n: $got"; bad=1; fi
done < /tmp/j2a-ranges.txt
checked=$(grep -c . /tmp/j2a-ranges.txt)
(( bad == 0 )) && echo "verified: all $checked allocated ranges on $DEV equal the image" || { echo "verification failed"; exit 1; }
