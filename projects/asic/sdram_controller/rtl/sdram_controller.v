 ///////////////////////////////////////////////////////////////////////////////
 // $Id: sdram_controller.v  2026-02-26 Nick Marais $
 //
 // Module: sdram_controller.v
 // Project: Self Study
 // Description: This module is built to control the logic to perform read/writes
 //              to a Hynix HY57V641620FTP-H SDRAM IC mounted onto a devboard with
 //              a EP4CE6E22C8N FPGA running at 50MHz.
 //
 // Change history: Rev 0.4
 //
 ///////////////////////////////////////////////////////////////////////////////

module sdram_controller (
    // System Interface (Internal pins to Host)
    input  wire         clk,            // FPGA clock signal
    input  wire         rst_n,          // Active-low reset signal
    input  wire         wr_request,     // Host sends a write request to ram
    input  wire         rd_request,     // Host sends a read request to ram
    input  wire [21:0]  addr,           // Host sends the address for ram to read/write from/to
    input  wire [15:0]  data_in,        // Host sends data to be written to the address after wr_request is high
    output reg  [15:0]  data_out,       // Data read from ram and sent to host after rd_request is high
    output reg          data_valid,     // Pulses high for one cycle when data_out holds valid read data
    output reg          ready,          // Signal from SDRAM to host to signal next request

    // SDRAM Interface (external pins to SDRAM)
    output wire         CLK,            // FPGA clock signal passed to SDRAM for internal operation
    output reg          CKE,            // Clock enable for SDRAM to allow specialty states such as power-down/suspend/refresh
    output wire         CS_n,           // Active-low Chip Select pin that enables/disables all except CLK, CKE, UDQM, LDQM
    output wire         RAS_n,          // Active-low Row Address Strobe
    output wire         CAS_n,          // Active-low Column Address Strobe
    output wire         WE_n,           // Active-low Write Enable signal
    output reg  [1:0]   BA,             // Bank Address
    output reg  [11:0]  A,              // Row Address RA0-RA11, Column Address CA0-CA7 & Auto-precharge flag A10
    output reg          UDQM,           // Controls output buffers in read mode
    output reg          LDQM,           // Masks input data in write mode
    inout  wire [15:0]  DQ              // Multiplexed data input / output
);

    // Create static parameters for module use on targeted FPGA
    parameter  CLK_FREQ_MHZ     = 50;  // System clock frequency in MHz;
    parameter  CAS_LATENCY      = 2;   // CAS latency: 2 or 3 (HY57V641620FTP-H)

    // Timing localparams — all derived from CLK_FREQ_MHZ using ceiling division:
    // ceil(t_ns * MHz / 1000) = (t_ns * CLK_FREQ_MHZ + 999) / 1000
    localparam WAIT_200US       = CLK_FREQ_MHZ * 200;                   // 200 µs power-on stabilisation
    localparam WAIT_tRP         = (20  * CLK_FREQ_MHZ + 999) / 1000;    // tRP  = 20 ns min  (precharge time)
    localparam WAIT_tRCD        = (20  * CLK_FREQ_MHZ + 999) / 1000;    // tRCD = 20 ns min  (RAS-to-CAS delay)
    localparam WAIT_tRAS        = (42  * CLK_FREQ_MHZ + 999) / 1000;    // tRAS = 42 ns min  (row active time)
    localparam WAIT_tRC         = (63  * CLK_FREQ_MHZ + 999) / 1000;    // tRC  = 63 ns min  (row cycle time)
    localparam WAIT_tMRD        = 2;                                    // tMRD = 2 CLK min  (MRS command time, spec-fixed)
    localparam WAIT_tDPL        = 2;                                    // tDPL = 2 CLK min (data-in to precharge, spec fixed)
    localparam REFRESH_INTERVAL = (15625 * CLK_FREQ_MHZ) / 1000;        // < 15.625 µs (64 ms / 4096 rows)
    localparam REFRESH_COUNT_W   = $clog2(REFRESH_INTERVAL + 1);         // counter width for refresh timer
    localparam REFRESH_TERMINAL = REFRESH_INTERVAL - 1; // explicit slice at compare site avoids width mismatch

    // tRAS implicit cycle counts — both paths must satisfy WAIT_tRAS.
    // Each command state occupies 1 cycle; the generic WAIT state supplies the
    // remaining timing margin, so cycle counts are the same as before:
    // Read:  OP_ACTIVATE(1) + WAIT(WAIT_tRCD) + OP_READ(1) + OP_READ_WAIT(CAS_LATENCY) = WAIT_tRCD+CAS_LATENCY+2
    // Write: OP_ACTIVATE(1) + WAIT(WAIT_tRCD) + OP_WRITE(1) + WAIT(WAIT_tDPL)          = WAIT_tRCD+WAIT_tDPL+2
    localparam TRAS_READ_CYCLES  = WAIT_tRCD + CAS_LATENCY + 2;
    localparam TRAS_WRITE_CYCLES = WAIT_tRCD + WAIT_tDPL   + 2;

    // State machine parameters for initialisation
    localparam INIT_WAIT         = 4'd0;  // Assert CKE, enter WAIT for 200 µs power-on stabilisation
    localparam INIT_PRECHARGE    = 4'd1;  // Issue PRECHARGE ALL, then WAIT tRP
    localparam INIT_AUTO_REFRESH = 4'd2;  // Issue AUTO REFRESH, then WAIT tRC (runs twice via refresh_iter)
    localparam WAIT              = 4'd3;  // Generic timed wait: counts sm_count to wait_duration, then jumps to wait_next_state
    localparam INIT_LOAD_MODE    = 4'd4;  // Issue MRS, then WAIT tMRD
    localparam IDLE              = 4'd5;  // Ready for host requests

    // State machine parameters for operation
    localparam OP_ACTIVATE       = 4'd6;
    localparam OP_READ           = 4'd7;
    localparam OP_READ_WAIT      = 4'd8;
    localparam OP_WRITE          = 4'd9;
    localparam OP_PRECHARGE      = 4'd10;
    localparam OP_REFRESH        = 4'd11;

    // sm_count width auto-sized to the largest wait value (WAIT_200US)
    localparam SM_COUNT_W       = $clog2(WAIT_200US + 1);

    // Synthesis-time tRAS violation check: instantiating an undefined module causes a compile error
    generate
        if (TRAS_READ_CYCLES < WAIT_tRAS) begin : gen_tRAS_read_check
            ASSERTION_tRAS_READ_VIOLATION  u_tRAS_read  ();
        end
        if (TRAS_WRITE_CYCLES < WAIT_tRAS) begin : gen_tRAS_write_check
            ASSERTION_tRAS_WRITE_VIOLATION u_tRAS_write ();
        end
    endgenerate

    // Simulation-time tRAS violation check
    `ifndef SYNTHESIS
    initial begin
        if (TRAS_READ_CYCLES < WAIT_tRAS)
            $fatal(1, "tRAS violation: read path provides %0d cycles, need %0d (CLK=%0dMHz)",
                   TRAS_READ_CYCLES, WAIT_tRAS, CLK_FREQ_MHZ);
        if (TRAS_WRITE_CYCLES < WAIT_tRAS)
            $fatal(1, "tRAS violation: write path provides %0d cycles, need %0d (CLK=%0dMHz)",
                   TRAS_WRITE_CYCLES, WAIT_tRAS, CLK_FREQ_MHZ);
    end
    `endif  // SYNTHESIS

    // Create internal non-negative signals
    reg cs;
    reg ras;
    reg cas;
    reg we;

    // create flipflop to hold addr data independent of host for cycle
    reg [21:0] addr_internal;

    reg [3:0]            state;
    reg [SM_COUNT_W-1:0] sm_count;
    reg                  is_write;
    // dq_wr is used to reduce unnecessary activation during read/write decisions
    reg dq_wr;
    reg [REFRESH_COUNT_W-1:0] refresh_count;
    reg refresh_req;

    // Generic WAIT state registers
    reg [3:0]            wait_next_state;   // state to enter after wait expires
    reg [SM_COUNT_W-1:0] wait_duration;     // sm_count target (WAIT runs for wait_duration+1 cycles)
    reg                  refresh_iter;      // 0 = first auto-refresh, 1 = second

    // Reset synchronizer: async assert, synchronous de-assert.
    // rst_n drives only these 2 FFs; rst_n_sync fans out to all main registers
    // as an internal net the PnR tool can freely buffer.
    reg [1:0] rst_sync;
    always @(posedge clk or negedge rst_n) begin : RST_SYNC
        if (!rst_n) rst_sync <= 2'b00;
        else        rst_sync <= {rst_sync[0], 1'b1};
    end
    wire rst_n_sync = rst_sync[1];


/*
######################################################################
#   PIN ASSIGNMENTS
######################################################################
*/
    assign CS_n  = ~cs;
    assign RAS_n = ~ras;
    assign CAS_n = ~cas;
    assign WE_n  = ~we;

    assign CLK = clk;
    assign DQ  = (dq_wr) ? data_in : 16'hzzzz;

/*
######################################################################
#   FSM SEQUENTIAL
######################################################################
*/
    always @(posedge clk or negedge rst_n_sync) begin : SEQUENTIAL
        if (!rst_n_sync) begin
            state           <= INIT_WAIT;
            sm_count        <= 0;
            ready           <= 0;
            addr_internal   <= 0;
            is_write        <= 0;
            refresh_count   <= 0;
            refresh_req     <= 0;
            data_valid      <= 0;
            wait_next_state <= INIT_WAIT;
            wait_duration   <= 0;
            refresh_iter    <= 0;

        end else begin
            // Refresh counter runs every cycle regardless of FSM state
            if (refresh_count == REFRESH_TERMINAL[REFRESH_COUNT_W-1:0]) begin
                refresh_count <= 0;
                refresh_req   <= 1;
            end else begin
                refresh_count <= refresh_count + 1'b1;
            end

            data_valid <= 0;

            case (state)

                // ----------------------------------------------------------------
                //  INITIALISATION SEQUENCE
                // ----------------------------------------------------------------

                // Bring CKE high, then wait 200 µs for power/clock stability
                INIT_WAIT: begin
                    wait_duration   <= WAIT_200US - 2;
                    wait_next_state <= INIT_PRECHARGE;
                    state           <= WAIT;
                end

                // PRECHARGE ALL issued combinationally; wait tRP
                INIT_PRECHARGE: begin
                    wait_duration   <= WAIT_tRP - 1;
                    wait_next_state <= INIT_AUTO_REFRESH;
                    state           <= WAIT;
                end

                // AUTO REFRESH issued combinationally; repeat twice via refresh_iter
                INIT_AUTO_REFRESH: begin
                    wait_duration <= WAIT_tRC - 1;
                    if (refresh_iter) begin
                        refresh_iter    <= 0;
                        wait_next_state <= INIT_LOAD_MODE;
                    end else begin
                        refresh_iter    <= 1;
                        wait_next_state <= INIT_AUTO_REFRESH;
                    end
                    state <= WAIT;
                end

                // MRS issued combinationally; wait tMRD
                INIT_LOAD_MODE: begin
                    wait_duration   <= WAIT_tMRD - 1;
                    wait_next_state <= IDLE;
                    state           <= WAIT;
                end

                // Generic timed wait: count sm_count to wait_duration then jump
                WAIT: begin
                    if (sm_count == wait_duration) begin
                        sm_count <= 0;
                        state    <= wait_next_state;
                    end else begin
                        sm_count <= sm_count + 1'b1;
                    end
                end

                // ----------------------------------------------------------------
                //  OPERATION SEQUENCE
                // ----------------------------------------------------------------

                IDLE: begin
                    ready <= 1;
                    if (refresh_req) begin
                        ready <= 0;
                        state <= OP_REFRESH;
                    end else if (rd_request | wr_request) begin
                        addr_internal <= addr;
                        ready         <= 0;
                        state         <= OP_ACTIVATE;
                        is_write      <= wr_request;
                    end
                end

                // ACTIVE issued combinationally; wait tRCD, then read or write
                OP_ACTIVATE: begin
                    wait_duration   <= WAIT_tRCD - 1;
                    wait_next_state <= is_write ? OP_WRITE : OP_READ;
                    state           <= WAIT;
                end

                OP_READ: begin
                    state <= OP_READ_WAIT;
                end

                // Wait for CAS latency then capture DQ
                OP_READ_WAIT: begin
                    if (sm_count == CAS_LATENCY - 1'b1) begin
                        data_out   <= DQ;
                        data_valid <= 1;
                        state      <= OP_PRECHARGE;
                        sm_count   <= 0;
                    end else begin
                        sm_count <= sm_count + 1'b1;
                    end
                end

                // WRITE issued combinationally; wait tDPL
                OP_WRITE: begin
                    wait_duration   <= WAIT_tDPL - 1;
                    wait_next_state <= OP_PRECHARGE;
                    state           <= WAIT;
                end

                // PRECHARGE ALL issued combinationally; wait tRP
                OP_PRECHARGE: begin
                    wait_duration   <= WAIT_tRP - 1;
                    wait_next_state <= IDLE;
                    state           <= WAIT;
                end

                // AUTO REFRESH issued combinationally; wait tRC
                OP_REFRESH: begin
                    refresh_req     <= 0;
                    wait_duration   <= WAIT_tRC - 1;
                    wait_next_state <= IDLE;
                    state           <= WAIT;
                end

                default: state <= INIT_WAIT;
            endcase
        end
    end

/*
######################################################################
#   COMBINATIONAL OUTPUT LOGIC
######################################################################
*/

    always @(*) begin : INIT_COMB
        // Default: Command Inhibit (CS_n=1 — SDRAM ignores command bus).
        // Every state that needs to issue a real command overrides cs below.
        CKE  = 1;  dq_wr = 0;
        cs   = 1;  ras   = 0;  cas = 0;  we = 0;   // NOP
        BA   = 0;  A     = 0;
        UDQM = 1;  LDQM  = 1;

        case (state)
            // INIT_WAIT, WAIT, IDLE — NOP; default values are sufficient
            INIT_WAIT,
            WAIT,
            IDLE: ;

            INIT_PRECHARGE: begin
                cs    = 1; ras = 1; cas = 0; we = 1;  // PRECHARGE ALL
                A[10] = 1;
            end

            INIT_AUTO_REFRESH: begin
                cs = 1; ras = 1; cas = 1; we = 0;  // AUTO REFRESH
            end

            INIT_LOAD_MODE: begin
                // A[6:4]=CAS_LATENCY, A[3]=0 sequential, A[2:0]=000 burst-length-1
                A  = {5'b00000, CAS_LATENCY[2:0], 4'b0000};
                cs = 1; ras = 1; cas = 1; we = 1;  // MRS
            end

            OP_ACTIVATE: begin
                cs = 1; ras = 1; cas = 0; we = 0;  // ACTIVE
                BA = addr_internal[21:20];
                A  = addr_internal[19:8];
            end

            OP_READ: begin
                cs      = 1; ras = 0; cas = 1; we = 0;  // READ
                BA      = addr_internal[21:20];
                A[7:0]  = addr_internal[7:0];
                A[10]   = 0;
                A[11:9] = 0;
                UDQM    = 0; LDQM = 0;
            end

            OP_READ_WAIT: begin
                // NOP; keep DQM enabled so the SDRAM drives DQ
                UDQM = 0; LDQM = 0;
            end

            OP_WRITE: begin
                cs      = 1; ras = 0; cas = 1; we = 1;  // WRITE
                BA      = addr_internal[21:20];
                A[7:0]  = addr_internal[7:0];
                A[10]   = 0;  // No auto-precharge
                A[11:9] = 0;
                UDQM    = 0; LDQM = 0;
                dq_wr   = 1;
            end

            OP_PRECHARGE: begin
                cs    = 1; ras = 1; cas = 0; we = 1;  // PRECHARGE ALL
                A[10] = 1;
            end

            OP_REFRESH: begin
                cs = 1; ras = 1; cas = 1; we = 0;  // AUTO REFRESH
            end

            default: ; // unreachable — NOP outputs already set above
        endcase
    end

endmodule
