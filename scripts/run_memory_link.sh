#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root/rtl_versions/external_memory_v1"
mkdir -p build
for top in tb_external_memory_link tb_external_memory_stress; do
    iverilog -g2012 -s "$top" -o "build/$top.sim" external_memory_link.v "$top.sv"
    vvp "build/$top.sim" | tee "build/$top.log"
    grep -q '^PASS: EXTERNAL MEMORY' "build/$top.log"
done
