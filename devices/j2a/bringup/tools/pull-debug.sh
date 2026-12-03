#!/bin/zsh
# Fetch the J2A measuring boot's debug bundle over the USB cable (SSH to 169.254.77.2, j2a-usbnet's link-local
# address, with the bring-up key) into debug/<time>/, unpack it and print the summary. The Mac's end of the cable
# takes a 169.254.x.x address by itself a few seconds after Linux brings usb0 up. (socat's port 7777 returned an
# empty bundle on 2026-12-03; SSH works.)
#   tools/pull-debug.sh            [label]
set -euo pipefail
HERE=${0:A:h}; CASE=${HERE:h}
stamp=$(date +%Y%m%d-%H%M%S)${1:+-$1}
out=$CASE/debug/$stamp
mkdir -p $out
echo "$(date +%T) host time; fetching from 169.254.77.2 over SSH ..."
ssh -i ~/.ssh/id_ed25519_ipad3 -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=15 -o ServerAliveInterval=10 \
  -o UserKnownHostsFile=$HOME/.ssh/known_hosts_j2a_linux root@169.254.77.2 /usr/lib/j2a/debug-bundle > $out/bundle.tgz
size=$(stat -f %z $out/bundle.tgz)
(( size > 0 )) || { echo "empty bundle: is usb0 up (ifconfig | grep -B3 169.254)?"; exit 1; }
tar -xzf $out/bundle.tgz -C $out
echo "bundle $((size / 1024)) KiB -> $out"
python3 -I $HERE/debug-summary.py $out/j2a-debug-* | tee $out/summary.txt
