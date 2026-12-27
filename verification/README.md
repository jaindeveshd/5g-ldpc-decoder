# Archived RTL verification and reproducibility

The TSV summaries are transcribed from separate archived frozen checkpoints: V15.1 extended verification, V16 external-memory full lifting-size sweep, and V16 external-memory protocol suite. Timing columns and raw log filenames were intentionally omitted. They report the original test outcomes, not a fresh execution in this repository.

The `vectors/` ZIP files contain the exact reference fixtures and manifests archived with V15.1; the corresponding V16 fixtures were checked byte-for-byte against them. The fixtures are split by graph/lifting-size set for convenient storage. They contain simulated test data only, not foundry material. The scripts extract them into the local ignored build directory.

## Run from the repository root

Prerequisites: Bash, Python 3.9+, Icarus Verilog (`iverilog` and `vvp`). Optional: Yosys for the generic synthesis examples.

```bash
bash scripts/run_verified_regression.sh v15_1 smoke
bash scripts/run_verified_regression.sh v16 smoke
bash scripts/run_memory_link.sh
```

Each decoder smoke suite runs one protocol case and BG1/BG2 Zc=2. For all 111 archived cases:

```bash
bash scripts/run_verified_regression.sh v15_1 full
bash scripts/run_verified_regression.sh v16 full
```

Full runs may take substantial time at large lifting sizes. The portability runner was created for this public snapshot; its RTL and fixtures are archived originals, but the runner itself must be executed in a compatible local environment before treating any new results as reproduced.

## Generic synthesis example (not foundry signoff)

```bash
cd rtl_versions/v16
mkdir -p build
yosys -s synthesis_generic.ys
```

V16 selects `EXTERNAL_MEMORY=1` for synthesis and checks that the intended memory adapter/link survives elaboration. V15.1 has a separate generic synthesis entry point. The scripts intentionally do not map to a foundry cell library. Review mapped design and physical constraints separately.
