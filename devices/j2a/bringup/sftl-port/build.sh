#!/bin/sh
# Build the userspace SFTL harness from src/ (the port) against the kernel shims.
set -e
cd "$(dirname "$0")"
cp src/apple-ppn.h shim/linux/mtd/apple-ppn.h
cp src/apple-ppn-access.h shim/linux/mtd/apple-ppn-access.h
clang -std=gnu11 -O1 -g -Wall -Wno-unused-function -Ishim -Isrc -o harness \
  harness.c src/apple-sftl-core.c src/apple-sftl-account.c src/apple-sftl-reclaim.c src/apple-sftl-vfl.c shim/rbtree.c shim/kglue.c
