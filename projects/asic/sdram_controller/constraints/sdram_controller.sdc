###############################################################################
# sdram_controller.sdc
# Timing constraints for sdram_controller.v targeting HY57V641620FTP-H at 50 MHz
#
# Timing values sourced from:
#   Hynix HY57V641620FTP-H Datasheet Rev 1.0 Apr 2007, AC Characteristics p.10
#   CAS Latency = 2  (-H speed grade, 133 MHz max rated)
#
# The datasheet AC Characteristics table contains two distinct groups of values:
#
#   Group A — Command sequencing timings (tRP, tRCD, tRAS, tRC, tMRD, tDPL)
#             These define minimum gaps *between SDRAM commands* and are encoded
#             in the RTL as clock-cycle wait counts (WAIT_tRP, WAIT_tRCD, etc.).
#             They do NOT appear in this SDC — they are already in the FSM.
#
#   Group B — Pin I/O setup/hold timings (tCS, tCH, tAS, tAH, tDS, tDH, tAC2, tOH)
#             These define setup and hold windows at the physical pins relative
#             to the clock edge. They map directly to set_input/output_delay
#             directives below.
###############################################################################

# =============================================================================
# CLOCKS
# =============================================================================

# System clock: 50 MHz → 20 ns period
create_clock -name clk -period 20.000 [get_ports clk]

# CLK output is a direct wire copy of clk (assign CLK = clk).
# Declare as a generated clock so the tool tracks the phase relationship and
# does not treat it as a new, unconstrained clock domain.
create_generated_clock -name CLK_SDRAM \
    -source [get_ports clk] \
    -divide_by 1 \
    [get_ports CLK]

# Clock uncertainty: accounts for PLL jitter and board-level clock skew
# between the FPGA clock input and the SDRAM CLK pin.
set_clock_uncertainty 0.5 [get_clocks clk]

# =============================================================================
# RESET — async assertion path excluded from timing
# =============================================================================
# rst_n asserts asynchronously. The RST_SYNC block (two-stage synchroniser)
# handles metastability on de-assertion. The raw async assertion path through
# the synchroniser is not a meaningful setup/hold arc and is excluded.
set_false_path -from [get_ports rst_n]

# =============================================================================
# OUTPUT DELAYS — SDRAM command bus
# =============================================================================
# Registered by the SDRAM on the rising edge of CLK_SDRAM.
#
#   tCS = 1.5 ns  Command Setup Time  [datasheet p.10]
#   tCH = 0.8 ns  Command Hold Time
#
# -max constrains setup:  output must be stable tCS before the SDRAM clock edge.
# -min constrains hold:   output must not change earlier than tCH after the edge
#                         (expressed as a negative delay from the launching edge).

set_output_delay -max  1.5 -clock clk [get_ports {CS_n RAS_n CAS_n WE_n}]
set_output_delay -min -0.8 -clock clk [get_ports {CS_n RAS_n CAS_n WE_n}]

# =============================================================================
# OUTPUT DELAYS — SDRAM address and bank select
# =============================================================================
#   tAS = 1.5 ns  Address Setup Time  [datasheet p.10]
#   tAH = 0.8 ns  Address Hold Time

set_output_delay -max  1.5 -clock clk [get_ports {A[*] BA[*]}]
set_output_delay -min -0.8 -clock clk [get_ports {A[*] BA[*]}]

# =============================================================================
# OUTPUT DELAYS — Clock Enable
# =============================================================================
#   tCKS = 1.5 ns  CKE Setup Time  [datasheet p.10]
#   tCKH = 0.8 ns  CKE Hold Time

set_output_delay -max  1.5 -clock clk [get_ports CKE]
set_output_delay -min -0.8 -clock clk [get_ports CKE]

# =============================================================================
# OUTPUT DELAYS — SDRAM data bus and masks (writes only)
# =============================================================================
# DQ is driven by the FPGA only during write cycles (dq_wr=1); the SDRAM
# latches it on the rising edge immediately following the WRITE command.
#
#   tDS = 1.5 ns  Data Input Setup Time  [datasheet p.10]
#   tDH = 0.8 ns  Data Input Hold Time
#
# UDQM/LDQM share the same timing requirement as DQ.

set_output_delay -max  1.5 -clock clk [get_ports {DQ[*]}]
set_output_delay -min -0.8 -clock clk [get_ports {DQ[*]}]

set_output_delay -max  1.5 -clock clk [get_ports {UDQM LDQM}]
set_output_delay -min -0.8 -clock clk [get_ports {UDQM LDQM}]

# =============================================================================
# INPUT DELAYS — SDRAM data bus (reads only)
# =============================================================================
# The SDRAM and FPGA share the same clock. After the READ command clock edge,
# the SDRAM drives DQ within tAC2 (max). The FPGA controller samples DQ after
# CAS_LATENCY cycles (2 cycles = 40 ns later at 50 MHz).
#
# The STA tool analyses the capture path: from the clock edge that launches DQ
# at the SDRAM to the capture edge in OP_READ_WAIT inside the FPGA.
#
#   tAC2 = 6.0 ns max  Access Time from Clock (CL=2)  [datasheet p.10]
#   tOH  = 2.0 ns min  Data-out Hold Time
#
# -max 6.0: DQ arrives no later than 6.0 ns after the launching clock edge.
#           Leaves 14 ns (20 ns - 6 ns) for routing + FF setup.
# -min 2.0: DQ remains valid for at least 2.0 ns after the launching edge,
#           satisfying the hold check at the capture FF.

set_input_delay -max 6.0 -clock clk [get_ports {DQ[*]}]
set_input_delay -min 2.0 -clock clk [get_ports {DQ[*]}]

# =============================================================================
# HOST INTERFACE — I/O delays
# =============================================================================
# rd_request, wr_request, addr, and data_in are driven by an upstream block

set_input_delay  -max 2.0 -clock clk [get_ports {rd_request wr_request}]
set_input_delay  -max 2.0 -clock clk [get_ports {addr[*] data_in[*]}]
set_output_delay -max 2.0 -clock clk [get_ports {ready data_valid data_out[*]}]
