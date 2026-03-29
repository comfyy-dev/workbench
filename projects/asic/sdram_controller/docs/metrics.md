# Implementation Metrics: Pre-SDC vs Post-SDC

Comparison of two Libre-Lane / OpenROAD flow runs on `sdram_controller.v` targeting
SkyWater SKY130 HD (sky130_fd_sc_hd), 50 MHz clock.

Changes introduced between runs:
- **Reset synchronizer** — 2-stage async-assert / sync-deassert on `rst_n`
- **SDC constraints** — `sdram_controller.sdc` with clock definition and SDRAM I/O delays from datasheet (tCS/tAH/tAC2/tOH)

---

## Synthesis

| Metric | Pre-SDC | Post-SDC | Δ |
|--------|---------|---------|---|
| Logic cells | 318 | 321 | +3 |
| Sequential elements (FFs) | 78 | 80 | +2 (synchronizer) |
| Gate area (µm²) | 4 115.2 | 4 171.5 | +56.3 (+1.4%) |

---

## Timing — Post-PNR (all 9 corners)

### Setup slack (worst slack across corners)

| Corner | Pre-SDC (ns) | Post-SDC (ns) | Δ (ns) |
|--------|-------------|--------------|--------|
| nom_tt_025C_1v80 | +4.887 | +11.474 | +6.587 |
| nom_ss_100C_1v60 | +4.131 | +5.126 | +0.995 |
| nom_ff_n40C_1v95 | +5.172 | +13.586 | +8.414 |
| **Overall worst** | **+4.113** | **+4.922** | **+0.809** |

### Hold slack (worst slack across corners)

| Corner | Pre-SDC (ns) | Post-SDC (ns) | Δ (ns) |
|--------|-------------|--------------|--------|
| nom_tt_025C_1v80 | +0.326 | +0.489 | +0.163 |
| nom_ss_100C_1v60 | +0.901 | +0.984 | +0.083 |
| nom_ff_n40C_1v95 | +0.114 | +0.142 | +0.028 |
| **Overall worst** | **+0.112** | **+0.134** | **+0.022** |

### Violations

| Check | Pre-SDC | Post-SDC | Δ |
|-------|---------|---------|---|
| Setup violations | 0 | 0 | — |
| Hold violations | 0 | 0 | — |
| Max slew violations | **133** | **0** | −133 ✓ |
| Max fanout violations | **1** | **0** | −1 ✓ |

---

## Power (nom_tt_025C_1v80)

| Domain | Pre-SDC (µW) | Post-SDC (µW) | Δ |
|--------|-------------|--------------|---|
| Sequential | 256.2 | 170.3 | −85.9 (−33.5%) |
| Combinational | 325.1 | 25.4 | −299.7 (−92.2%) |
| Clock | 217.7 | 216.9 | −0.8 (−0.4%) |
| **Total** | **799.0** | **483.5** | **−315.5 (−39.5%)** |

---

## Physical Implementation

| Metric | Pre-SDC | Post-SDC | Δ |
|--------|---------|---------|---|
| Core utilisation | 77.88% | 85.35% | +7.47% |
| Core area (µm²) | 8 134.1 | 8 175.3 | +41.2 (+0.5%) |
| Die area (µm²) | 11 446 | 11 579 | +133 (+1.2%) |
| Hold buffers inserted | 60 | 145 | +85 |
| Timing repair buffers | 165 | 224 | +59 |
| Detail route wirelength (µm) | 13 473 | 17 758 | +4 285 (+31.8%) |
| Detail route vias | 3 417 | 3 869 | +452 (+13.2%) |

---

## IR Drop (nom_tt_025C_1v80)

| Rail | Pre-SDC worst (V) | Post-SDC worst (V) |
|------|------------------|-------------------|
| VPWR (1.8 V) | 4.45 × 10⁻⁴ | 3.02 × 10⁻⁴ |
| VGND | 4.03 × 10⁻⁴ | 4.17 × 10⁻⁴ |

---

## Sign-off

| Check | Pre-SDC | Post-SDC |
|-------|---------|---------|
| Magic DRC | PASS | PASS |
| KLayout DRC | PASS | PASS |
| LVS | **FAIL** | **PASS** |
| GDS XOR | PASS | PASS |