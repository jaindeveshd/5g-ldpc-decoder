#!/usr/bin/env bash
# Portable runner for the archived V15.1 and V16 verification benches.
# Existing frozen RTL is unmodified; outputs stay under the selected version's build/.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
version="${1:-v16}"
scope="${2:-smoke}"
case "$version" in v15_1|v16) ;; *) echo "Usage: bash $0 {v15_1|v16} {smoke|full}" >&2; exit 2;; esac
case "$scope" in smoke|full) ;; *) echo "Invalid scope: $scope" >&2; exit 2;; esac
command -v iverilog >/dev/null
command -v vvp >/dev/null
command -v python3 >/dev/null
cd "$root/rtl_versions/$version"
mkdir -p build/fixtures build/logs
python3 - "$root/verification/vectors" "$PWD/build/fixtures" <<'PY'
import pathlib,sys,zipfile
src,dst=map(pathlib.Path,sys.argv[1:])
archives=sorted(src.glob("*.zip"))
assert archives, "Missing checked-in fixture ZIP files"
for archive in archives:
    with zipfile.ZipFile(archive) as z:
        for name in z.namelist():
            target=(dst/name).resolve()
            if not target.is_relative_to(dst.resolve()):
                raise ValueError(f"Unsafe fixture path: {name}")
        z.extractall(dst)
PY
reg="$PWD/build/fixtures/regression"
romref="$reg/extended/vectors/rom_reference.mem"
manifest="$reg/extended/vectors/manifest.tsv"
test -s "$romref"
test -s "$manifest"
if [[ "$version" == v16 ]]; then
    protocol_top=tb_v16_protocol
    sweep_top=tb_v16_sweep
    protocol_tb=external_memory/tb/tb_v16_protocol.sv
    sweep_tb=external_memory/tb/tb_v16_sweep.sv
else
    protocol_top=tb_ldpc_5g_axi_top
    sweep_top=tb_ldpc_5g_axi_top
    protocol_tb=regression/extended/tb/tb_protocol.sv
    sweep_tb=regression/extended/tb/tb_sweep.sv
fi
iverilog -g2012 -I regression/extended/tb -s "$protocol_top" -o build/protocol.sim -f rtl_sources.f "$protocol_tb"
iverilog -g2012 -I regression/extended/tb -s "$sweep_top" -o build/sweep.sim -f rtl_sources.f "$sweep_tb"
printf 'Test\tResult\n' > build/results.tsv
n=0
for mode in invalid consecutive early missing reset_load reset_decode reset_output busy zero_limit; do
    [[ "$scope" == full || "$mode" == invalid ]] || continue
    vvp build/protocol.sim "+ROOT=$reg" "+MODE=$mode" "+ROMREF=$romref" | tee "build/logs/protocol_$mode.log"
    grep -q "^PASS: PROTOCOL $mode" "build/logs/protocol_$mode.log"
    printf 'protocol_%s\tPASS\n' "$mode" >> build/results.tsv
    n=$((n+1))
done
while IFS=$'\t' read -r name bg zc ils limit success iter count input_errors output_errors; do
    [[ "$scope" == full || "$name" == sweep_bg1_ils0_zc2 || "$name" == sweep_bg2_ils0_zc2 ]] || continue
    vvp build/sweep.sim "+CASE=$reg/extended/vectors/$name" "+BG=$bg" "+ZC=$zc" "+LIMIT=$limit" "+SUCCESS=$success" "+ITER=$iter" "+N=$count" "+ROMREF=$romref" | tee "build/logs/$name.log"
    grep -q "^PASS: END-TO-END" "build/logs/$name.log"
    printf '%s\tPASS\n' "$name" >> build/results.tsv
    n=$((n+1))
done < <(tail -n +2 "$manifest" | tr -d '\r')
if [[ "$scope" == full ]]; then test "$n" -eq 111; else test "$n" -eq 3; fi
echo "PASS: $n $version $scope checks"
