# Decoder RTL snapshots

- `v15_1/`: frozen compressed-ROM RTL reference and extended verification benches.
- `v16/`: external-memory-capable RTL checkpoint, including its external-memory link, adapter and V16-specific benches.
- `external_memory_v1/`: standalone memory-link RTL and directed/stress benches.

The source files were extracted without RTL edits from the archived frozen checkpoints. Version-specific file lists keep different versions and testbench tops isolated. V16's external-mode verification uses its explicit external-memory testbenches, not the original AXI testbench.

See [verification instructions](../verification/README.md) for commands and archived results and [implementation status](../docs/implementation-status.md) for the scope of the ASIC work.
