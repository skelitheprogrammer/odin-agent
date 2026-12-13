#!/usr/bin/env bash
set -euo pipefail

odin build ./src -o:speed -lto:thin -out:odin-agent