#!/bin/zsh
# Fetch the J2A measuring boot's debug bundle over the USB cable (the iPad's j2a-usbnet: 169.254.77.2:7777) into
# debug/<time>/, unpack it and print the summary. The Mac's end of the cable takes a 169.254.x.x address by itself
# a few seconds after Linux brings usb0 up.
#   tools/pull-debug.sh            [label]
set -euo pipefail
HERE=${0:A:h}; CASE=${HERE:h}
stamp=$(date +%Y%m%d-%H%M%S)${1:+-$1}
out=$CASE/debug/$stamp
mkdir -p $out
echo "$(date +%T) host time; fetching from 169.254.77.2:7777 ..."
nc -w 120 169.254.77.2 7777 > $out/bundle.tgz
size=$(stat -f %z $out/bundle.tgz)
(( size > 0 )) || { echo "empty bundle: is usb0 up (ifconfig | grep -B3 169.254)?"; exit 1; }
tar -xzf $out/bundle.tgz -C $out
echo "bundle $((size / 1024)) KiB -> $out"
python3 -I $HERE/debug-summary.py $out/j2a-debug-* | tee $out/summary.txt
