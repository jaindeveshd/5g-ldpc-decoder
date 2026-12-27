# Implementation status — December 2026

The project has evolved from the original block-by-block RTL implementation to a serial, area-conscious ASIC-oriented decoder preserving the signed 8-bit Min-Sum datapath, both 5G NR base graphs and configurable lifting sizes. The original repository directories remain available for study and regression.

## Logical architecture

```mermaid
flowchart LR
    H[Host processor] --> A[AXI4-Lite control and AXI4-Stream I/O]
    A --> L[LLR loader]
    R[Shared compressed base-graph ROM] --> C[Layer and iteration controller]
    L --> C
    C --> D[Serial CNU/VNU layer datapath]
    D --> C
    C --> S[Syndrome and early termination]
    S --> A
    D <--> M[Memory adapter]
    M <--> E[External memory link]
    E <--> X[External memory model / future board bridge]
```

V15.1 is the frozen RTL reference for the compressed graph-ROM decoder. V16 adds an external-memory option for LLR and message storage while retaining the legacy memory path via a configuration parameter. The diagram shows the logical external-memory configuration, **not** a final pad-level pinout or fabricated board.

## Archived verification

| Configuration | Cases | Archived result |
|---|---:|---|
| V15.1 extended regression | 111 | 111 PASS |
| V16 external-memory BG/lifting-size sweep | 102 | 102 PASS |
| V16 external-memory protocol tests | 9 | 9 PASS |

The V16 sweep covers both base graphs across the 51 supported lifting sizes. Protocol scenarios include invalid configuration, consecutive frames, early/missing TLAST, reset during load/decode/output, busy protection and zero iteration limit. These records refer to frozen RTL simulation checkpoints, not complete silicon validation, exhaustive protocol coverage or a final routed netlist.

## Physical implementation and remaining work

The ASIC migration is in progress. The design trades compute parallelism for reduced logic area and shares graph metadata; external message storage avoids relying on unavailable on-chip SRAM macros. Physical implementation investigations address logic area, electrical limits (transition, fanout and capacitance), placement legality, power distribution and routing congestion.

This public repository intentionally omits foundry libraries, PDK-dependent scripts, proprietary layout geometry, internal physical checkpoints and mapped netlists. Those require the authorized technology environment and separate review. The included generic Yosys scripts are portable synthesis entry points; they are not technology signoff scripts.

Remaining milestones:
- Reconcile the accepted RTL and mapped candidate with formal and gate-level functional verification.
- Complete legal floorplanning and placement, power delivery, clock tree synthesis, global and detailed routing.
- Recheck extracted timing and electrical constraints, IR/EM, antenna, DRC and LVS with authorized technology views.
- Validate the external memory hardware/host bridge, end-to-end system interface, BER/FER and throughput.

No fabrication, final routed signoff or post-silicon operation is claimed here.
