# SDRAM Controller

Synthesisable Verilog SDRAM controller targeting the **Hynix HY57V641620FTP-H** (64Mbit, ×16,
4-bank) on a dev board with an **Intel Cyclone IV EP4CE6E22C8N** FPGA at 50 MHz.
Physical implementation flow run via **Libre-Lane / OpenROAD** on **SkyWater SKY130 HD**.

---

## Repository layout

```
rtl/
  sdram_controller.v      — Controller RTL (Verilog-2001)
dv/
  tb_sdram_controller.v   — Self-checking testbench
constraints/
  sdram_controller.sdc    — SDC timing constraints (datasheet-derived)
scripts/
  sdram.do                — ModelSim wave + run script
docs/
  Hynix HY57V641620FTP-H Datasheet.pdf
  Pin Map.xlsx
  metrics.md
config.json               — Libre-Lane flow configuration
```

---

## Interface

### Host (internal)

| Port | Dir | Width | Description |
|------|-----|-------|-------------|
| `clk` | in | 1 | System clock (50 MHz) |
| `rst_n` | in | 1 | Active-low async reset |
| `wr_request` | in | 1 | Assert for one cycle to issue a write |
| `rd_request` | in | 1 | Assert for one cycle to issue a read |
| `addr` | in | 22 | `[21:20]` bank, `[19:8]` row, `[7:0]` column |
| `data_in` | in | 16 | Write data; must be valid when `wr_request` asserted |
| `data_out` | out | 16 | Read data; valid when `data_valid` is high |
| `data_valid` | out | 1 | Pulses high for one cycle when `data_out` is valid |
| `ready` | out | 1 | High in IDLE; de-asserts when a request or refresh is in progress |

### SDRAM (external)

Standard SDRAM command bus: `CLK`, `CKE`, `CS_n`, `RAS_n`, `CAS_n`, `WE_n`, `BA[1:0]`,
`A[11:0]`, `UDQM`, `LDQM`, `DQ[15:0]`.

---

## Parameters

| Parameter | Default | Description |
|-----------|---------|-------------|
| `CLK_FREQ_MHZ` | 50 | System clock in MHz — all timing wait counts are derived from this |
| `CAS_LATENCY` | 2 | CAS latency cycles (2 or 3, per HY57V641620FTP-H speed grade) |

All SDRAM timing constants (tRP, tRCD, tRAS, tRC, tMRD, tDPL, refresh interval) are computed
at elaboration via ceiling division — no magic numbers, retargetable by changing `CLK_FREQ_MHZ`.

---

## Architecture

Two-always-block design: clocked sequential + combinational output decode.

**Initialisation sequence** (per JEDEC / HY57V641620FTP-H power-on requirements):

```
INIT_WAIT (200 µs) → INIT_PRECHARGE (ALL) → INIT_AUTO_REFRESH × 2 → INIT_LOAD_MODE → IDLE
```

**Operation:**

```
IDLE → OP_ACTIVATE → OP_READ  → OP_READ_WAIT  → OP_PRECHARGE → IDLE
                   → OP_WRITE →               → OP_PRECHARGE → IDLE
     → OP_REFRESH → IDLE
```

A free-running counter triggers `OP_REFRESH` every 15.6 µs (64 ms / 4096 rows) from any IDLE
state. A generic `WAIT` state handles all inter-command timing gaps; each command state is a
single cycle.

**Reset synchronizer:** `rst_n` feeds a 2-stage async-assert / synchronous-deassert chain.
The raw I/O pin drives only 2 flip-flops; the internal `rst_n_sync` net is freely bufferable
by the PnR tool, eliminating fanout and slew violations on the reset path.

**Synthesis-time tRAS check:** a `generate` block instantiates a non-existent module if
either the read or write path fails to meet tRAS, causing a compile error rather than a
silent timing violation.

---

## Simulation

Requires ModelSim (or Questa). From the project root:

```
vsim -do scripts/sdram.do
```

The testbench runs five tests at real 50 MHz timing (~200 µs init + operations):

| # | Test | Check |
|---|------|-------|
| 0 | Initialisation | `ready` asserts after PRECHARGE + 2× AUTO REFRESH + MRS |
| 1 | Write | ACTIVE → WRITE → PRECHARGE command sequence on monitor |
| 2 | Read | ACTIVE → READ → PRECHARGE; `data_out` / `data_valid` checked |
| 3 | Periodic refresh | Two AUTO REFRESH commands observed in 1600-cycle window |
| 4 | Back-to-back | Write immediately followed by read; both complete cleanly |

A command bus monitor in the testbench decodes `{RAS_n, CAS_n, WE_n}` on every `posedge CLK`
and prints each SDRAM command to the transcript.

---

## Physical implementation (SKY130 HD)

Libre-Lane config: `config.json`. SDC: `constraints/sdram_controller.sdc`.

Timing constraints are derived directly from the HY57V641620FTP-H AC Characteristics table
(CL=2, -H speed grade):

| Datasheet param | Value | SDC directive |
|-----------------|-------|---------------|
| tCS / tAS / tDS (setup) | 1.5 ns | `set_output_delay -max 1.5` |
| tCH / tAH / tDH (hold) | 0.8 ns | `set_output_delay -min -0.8` |
| tAC2 (data access, CL=2) | 6.0 ns max | `set_input_delay -max 6.0` |
| tOH (data-out hold) | 2.0 ns min | `set_input_delay -min 2.0` |

### Post-PnR results vs pre-SDC baseline

See [`METRICS_COMPARISON.md`](sdram_controller/docs/METRICS_COMPARISON.md) for full tables. Summary:

| Metric | Pre-SDC | Post-SDC |
|--------|---------|---------|
| Gate area (µm²) | 4 115 | 4 172 (+1.4%) |
| Setup WS (worst corner, ns) | +4.113 | +4.922 |
| Hold WS (worst corner, ns) | +0.112 | +0.134 |
| Max slew violations | **133** | **0** |
| Total power (µW) | 799 | 484 (−39.5%) |
| LVS | FAIL | **PASS** |
