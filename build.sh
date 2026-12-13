#!/bin/sh
# Build the most optimized binary.
set -e
cd "$(dirname "$0")"

odin build . \
    -o:speed \
    -lto:thin \
    -out:odin-agent

echo "Built odin-agent (speed + thin LTO)."
