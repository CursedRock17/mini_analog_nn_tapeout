# SKY 26c process setup

The target shuttle is **Tiny Tapeout SKY 26c**, using `sky130A` and the
`sky130_fd_sc_hd` standard-cell library. The development build occupies 1x2 digital
tiles and targets a 20 ns clock period (50 MHz); this is a constraint, not a
measured achievable clock frequency.

Configuration has been migrated from the inherited IHP template:

- GDS, precheck, gate-level, viewer, documentation, and FPGA actions use `ttsky26c`.
- GDS and the development container both select LibreLane **3.0.5**, matching the
  [SKY 26c action's default](https://github.com/TinyTapeout/tt-gds-action/blob/ttsky26c/action.yml).
  The web template's container still listed an older version when inspected; the
  explicit version here keeps the local environment and CI consistent.
- The hardening support tools are pinned to
  `01d5d2814fa9dd61e9d211e0b235a4a592a9316a` in CI and the development container.
  The startup script no longer silently pulls a different revision. An existing
  `tt/` directory is preserved and must be checked before reusing it.
- `src/config.json` explicitly names the PDK/library. Official support tools
  provide the SKY130 tile DEF, power pins, and routing limit of met4.
- `test/Makefile` uses SKY130 HD `primitives.v` and `sky130_fd_sc_hd.v`,
  `USE_POWER_PINS`, and unit-delay models for gate-level simulation. `test/tb.v`
  provides VPWR/VGND connections under GL_TEST, following the official SKY template.
- `info.yaml` describes the new `tt_um_mini_nn` top module and its actual pinout.

The official references are the
[SKY Verilog template](https://github.com/TinyTapeout/ttsky-verilog-template),
[HDL template selector](https://tinytapeout.com/hdl/templates/), and
[local hardening guide](https://tinytapeout.com/guides/local-hardening/).
The full PDK/tool container is not installed in the current workspace. Actual
SKY130 mapping, routing, timing, and DRC/LVS are separate verification steps;
functional RTL and generic synthesis cannot establish those results. An initial
`synth -noabc` structural check completed with zero reported problems, four MAC
instances, and no inferred memories. Its generic cell count is not a SKY130 area
estimate; library mapping and placement may materially change it.

The template's author field is still blank pending the owner's supplied author
name. The official metadata validator rejects that field, so it must be filled
before the hardening workflow can progress. No author identity is invented.

## Analog-slot boundary

The requested 1x2 analog slot remains a physical-integration requirement. The
current repository is a **digital development flow**, not a completed analog-slot
submission. The official digital tool selects `tt_block_1x2_pg.def` (161.00 by
225.76 micrometers); an analog slot uses a different DEF and pin arrangement.
Selecting `tiles: 1x2` alone does not convert a digital macro into an analog macro.

Before analog-slot submission, adapt the floorplan and top-level power/analog
ports to the [SKY analog template](https://github.com/TinyTapeout/ttsky-analog-template)
and [analog specifications](https://tinytapeout.com/specs/analog/), then export and
precheck the correct custom GDS/LEF. Analog pins and any optional analog supply
must match the actual reservation. The digital RTL can be reused in that flow,
but this development build's GDS must not be submitted as if that work were done.
