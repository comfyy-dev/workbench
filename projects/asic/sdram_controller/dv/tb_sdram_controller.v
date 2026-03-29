`timescale 1ns / 1ps
///////////////////////////////////////////////////////////////////////////////
// tb_sdram_controller.v
//
// Testbench for sdram_controller.v
//
// Strategy:
//   Run at CLK_FREQ_MHZ=50 (real hardware speed) with a 20 ns clock period.
//   All timing localparams match real 50 MHz operation.
//
//   Derived values at CLK_FREQ_MHZ=50, CAS_LATENCY=2:
//     WAIT_200US       = 10000
//     WAIT_tRP         = 1
//     WAIT_tRCD        = 1
//     WAIT_tRC         = 4
//     WAIT_tMRD        = 2
//     REFRESH_INTERVAL = 781  (refresh fires every 781 cycles, ~15.6 us)
//
//   Init sequence length: 10000 + 2 + 5 + 5 + 3 = ~10015 clock cycles (~200 us)
//   Write cycle length  : 7 clock cycles (ACTIVATE+tRCD + WRITE+tDPL + PRECHARGE+tRP)
//   Read  cycle length  : 7 clock cycles (ACTIVATE+tRCD + READ + READ_WAIT + PRECHARGE+tRP)
//
// Note: Quartus EDA_TIME_SCALE is 1 ps, so $time returns picoseconds.
//       All $display timestamps divide $time by 1000 to show nanoseconds.
//
// Command monitor truth table — when CS_n=0 (chip selected), {RAS_n,CAS_n,WE_n}:
//   111 = NOP          011 = ACTIVE       101 = READ
//   100 = WRITE        010 = PRECHARGE    001 = AUTO REFRESH
//   000 = MRS
//
// Tests:
//   0. Initialisation  — controller reaches IDLE, ready asserted
//   1. Write           — correct ACTIVE + WRITE + PRECHARGE command sequence
//   2. Read            — correct ACTIVE + READ + PRECHARGE; data_out/data_valid checked
//   3. Refresh         — AUTO REFRESH command observed within idle window
//   4. Back-to-back    — write then read without gap
///////////////////////////////////////////////////////////////////////////////

module tb_sdram_controller;

    // -------------------------------------------------------------------------
    // Clock: 50 MHz  →  20 ns period  →  10 ns half-period
    // -------------------------------------------------------------------------
    localparam CLK_HALF_NS = 10;

    // -------------------------------------------------------------------------
    // FSM state constants — must match localparams inside sdram_controller
    // -------------------------------------------------------------------------
    localparam TB_IDLE     = 4'd5;
    localparam TB_OP_READ  = 4'd7;
    localparam TB_OP_WRITE = 4'd9;

    // -------------------------------------------------------------------------
    // DUT signal declarations
    // -------------------------------------------------------------------------
    reg         clk;
    reg         rst_n;
    reg         wr_request, rd_request;
    reg  [21:0] addr;
    reg  [15:0] data_in;
    wire [15:0] data_out;
    wire        ready;
    wire        data_valid;

    wire        CLK_SDRAM;
    wire        CKE;
    wire        CS_n, RAS_n, CAS_n, WE_n;
    wire [1:0]  BA;
    wire [11:0] A;
    wire        UDQM, LDQM;
    wire [15:0] DQ;

    // -------------------------------------------------------------------------
    // Testbench DQ driver — simulates the SDRAM IC returning data during reads.
    //
    // The DUT drives DQ only in OP_WRITE (dq_wr=1 in INIT_COMB).
    // In all other states dq_wr=0, so DUT presents 16'hzzzz on DQ.
    // The testbench enables dq_en only during read tests, so there is no
    // contention between the two drivers.
    // -------------------------------------------------------------------------
    reg [15:0] dq_tb;
    reg        dq_en;
    assign DQ = dq_en ? dq_tb : 16'hzzzz;

    // -------------------------------------------------------------------------
    // DUT instantiation — CLK_FREQ_MHZ=50 matches real hardware
    // -------------------------------------------------------------------------
    sdram_controller #(
        .CLK_FREQ_MHZ (50),
        .CAS_LATENCY  (2)
    ) dut (
        .clk        (clk),
        .rst_n      (rst_n),
        .wr_request (wr_request),
        .rd_request (rd_request),
        .addr       (addr),
        .data_in    (data_in),
        .data_out   (data_out),
        .ready      (ready),
        .data_valid (data_valid),
        .CLK        (CLK_SDRAM),
        .CKE        (CKE),
        .CS_n       (CS_n),
        .RAS_n      (RAS_n),
        .CAS_n      (CAS_n),
        .WE_n       (WE_n),
        .BA         (BA),
        .A          (A),
        .UDQM       (UDQM),
        .LDQM       (LDQM),
        .DQ         (DQ)
    );

    // -------------------------------------------------------------------------
    // Clock generation
    // -------------------------------------------------------------------------
    initial clk = 0;
    always #CLK_HALF_NS clk = ~clk;

    // -------------------------------------------------------------------------
    // SDRAM command bus monitor
    //
    // Samples on posedge CLK_SDRAM (same edge the real SDRAM latches commands).
    // CKE must be high for commands to be valid.
    // When CS_n=1, the chip ignores the command bus (INHIBIT) — silent.
    // When CS_n=0, {RAS_n, CAS_n, WE_n} decodes the command.
    //
    // NOP lines are suppressed to keep the output readable.
    // -------------------------------------------------------------------------
    always @(posedge CLK_SDRAM) begin
        if (CKE && !CS_n) begin
            case ({RAS_n, CAS_n, WE_n})
                3'b111: ;   // NOP — silent
                3'b011: $display("[%0d ns]  CMD: ACTIVE     BA=%0d  row=0x%03h",
                                 $time/1000, BA, A);
                3'b101: $display("[%0d ns]  CMD: READ       BA=%0d  col=0x%02h  AP=%0b",
                                 $time/1000, BA, A[7:0], A[10]);
                3'b100: $display("[%0d ns]  CMD: WRITE      BA=%0d  col=0x%02h  AP=%0b  DQ=0x%04h",
                                 $time/1000, BA, A[7:0], A[10], DQ);
                3'b010: $display("[%0d ns]  CMD: PRECHARGE  all=%0b",
                                 $time/1000, A[10]);
                3'b001: $display("[%0d ns]  CMD: AUTO REFRESH", $time/1000);
                3'b000: $display("[%0d ns]  CMD: MRS        A=0x%03h  CL=%0d  BT=%0b  BL=%0d",
                                 $time/1000, A, A[6:4], A[3], (1 << A[2:0]));
                default: $display("[%0d ns]  CMD: UNKNOWN {RAS_n,CAS_n,WE_n}=%03b",
                                  $time/1000, {RAS_n, CAS_n, WE_n});
            endcase
        end
    end

    // -------------------------------------------------------------------------
    // Task: do_write
    //
    // How it works:
    //   1. Assert wr_request and hold it high.
    //   2. Wait until the FSM enters OP_WRITE — this confirms the request was
    //      accepted (not swallowed by a refresh that fired first).
    //   3. Release wr_request.
    //   4. Wait for the FSM to return to IDLE (operation fully complete).
    //
    // Why hold wr_request? REFRESH_INTERVAL=781 cycles at 50 MHz means a refresh
    // can fire between the test issuing the request and IDLE seeing it. Holding
    // the request high ensures IDLE captures it on the very next cycle when
    // refresh_req is 0.
    // -------------------------------------------------------------------------
    task do_write;
        input [21:0] wr_addr;
        input [15:0] wr_data;
        begin
            @(negedge clk);
            addr       = wr_addr;
            data_in    = wr_data;
            wr_request = 1;

            // Hold until FSM enters OP_WRITE (past any interleaved refresh)
            @(posedge clk);
            while (dut.state !== TB_OP_WRITE) @(posedge clk);

            @(negedge clk);
            wr_request = 0;     // release once committed

            // Wait for FSM to return to IDLE
            @(posedge clk);
            while (dut.state !== TB_IDLE) @(posedge clk);

            $display("[%0d ns]  WRITE complete  addr=0x%06h  data=0x%04h",
                     $time/1000, wr_addr, wr_data);
        end
    endtask

    // -------------------------------------------------------------------------
    // Task: do_read
    //
    // How it works:
    //   1. Pre-drive DQ with the data the simulated SDRAM will return.
    //      The DUT has DQ hi-Z during reads (dq_wr=0), so no contention.
    //   2. Assert rd_request and hold it until FSM enters OP_READ.
    //   3. Release rd_request.
    //   4. Wait for IDLE. data_out was captured inside OP_READ_WAIT just before.
    //   5. Compare data_out to the expected value and report PASS/FAIL.
    //
    // Why pre-drive DQ before issuing rd_request?
    //   The DUT samples DQ at the end of OP_READ_WAIT (sm_count == CAS_LATENCY-1).
    //   Driving DQ early gives the testbench ample setup time at that sample point.
    // -------------------------------------------------------------------------
    task do_read;
        input [21:0] rd_addr;
        input [15:0] tb_data;   // value the simulated SDRAM places on DQ
        begin
            // Pre-drive DQ before request (DUT presents hi-Z during reads)
            dq_tb = tb_data;
            dq_en = 1;

            @(negedge clk);
            addr       = rd_addr;
            rd_request = 1;

            // Hold until FSM enters OP_READ
            @(posedge clk);
            while (dut.state !== TB_OP_READ) @(posedge clk);

            @(negedge clk);
            rd_request = 0;

            // Wait for FSM to return to IDLE (data_out now stable)
            @(posedge clk);
            while (dut.state !== TB_IDLE) @(posedge clk);

            dq_en = 0;  // release DQ

            if (data_out === tb_data)
                $display("[%0d ns]  READ  PASS  addr=0x%06h  got=0x%04h",
                         $time/1000, rd_addr, data_out);
            else
                $display("[%0d ns]  READ  FAIL  addr=0x%06h  got=0x%04h  expected=0x%04h",
                         $time/1000, rd_addr, data_out, tb_data);
        end
    endtask

    // -------------------------------------------------------------------------
    // Main stimulus
    // -------------------------------------------------------------------------
    initial begin
        // Default inputs
        rst_n      = 0;
        wr_request = 0;
        rd_request = 0;
        addr       = 22'h0;
        data_in    = 16'h0;
        dq_tb      = 16'h0;
        dq_en      = 0;

        // -------------------------------------------------------------------
        // Apply reset for 5 cycles then release
        // -------------------------------------------------------------------
        repeat (5) @(posedge clk);
        @(negedge clk);
        rst_n = 1;
        $display("[%0d ns]  Reset released — init sequence begins", $time/1000);

        // -------------------------------------------------------------------
        // TEST 0: Initialisation
        //
        // The controller must complete INIT_WAIT, INIT_PRECHARGE,
        // INIT_AUTO_REFRESH (twice via refresh_iter), INIT_LOAD_MODE, then
        // assert ready in IDLE. Observe the command monitor for:
        //   PRECHARGE  all=1
        //   AUTO REFRESH  (twice)
        //   MRS  A=0x020  CL=2  BT=0  BL=1
        // -------------------------------------------------------------------
        @(posedge clk);
        while (!ready) @(posedge clk);
        $display("[%0d ns]  TEST 0 PASS — init complete, ready=1", $time/1000);
        repeat (2) @(posedge clk);

        // -------------------------------------------------------------------
        // TEST 1: Write
        //
        // Address 22'h1ABC5E decodes as:
        //   BA  = addr[21:20] = 2'b01   (bank 1)
        //   row = addr[19:8]  = 12'hABC
        //   col = addr[7:0]   = 8'h5E
        //
        // Expected command monitor output:
        //   ACTIVE     BA=1  row=0xABC
        //   WRITE      BA=1  col=0x5E   AP=0   DQ=0xBEEF
        //   PRECHARGE  all=1
        // -------------------------------------------------------------------
        $display("[%0d ns]  TEST 1: Write", $time/1000);
        do_write(22'h1ABC5E, 16'hBEEF);
        repeat (2) @(posedge clk);

        // -------------------------------------------------------------------
        // TEST 2: Read
        //
        // Same address as the write. The testbench drives DQ=0xDEAD to
        // simulate the SDRAM returning data. There is no actual memory model,
        // so 0xDEAD is independent of what was written in TEST 1.
        //
        // Expected command monitor output:
        //   ACTIVE     BA=1  row=0xABC
        //   READ       BA=1  col=0x5E   AP=0
        //   PRECHARGE  all=1
        //
        // Expected result: data_out = 0xDEAD → PASS
        // -------------------------------------------------------------------
        $display("[%0d ns]  TEST 2: Read (expect 0xDEAD)", $time/1000);
        do_read(22'h1ABC5E, 16'hDEAD);
        repeat (2) @(posedge clk);

        // -------------------------------------------------------------------
        // TEST 3: Periodic auto-refresh observation
        //
        // REFRESH_INTERVAL = (15625 * 50) / 1000 = 781 cycles at 50 MHz.
        // Wait 1600 cycles in IDLE — at least 2 AUTO REFRESHes should appear.
        //
        // When it fires:
        //   1. IDLE detects refresh_req=1, deasserts ready, → OP_REFRESH
        //   2. OP_REFRESH sm_count=0: AUTO REFRESH command issued
        //   3. Count to WAIT_tRC=4, → IDLE, ready reasserted
        // -------------------------------------------------------------------
        $display("[%0d ns]  TEST 3: Watching for AUTO REFRESH (1600 cycle window)...", $time/1000);
        repeat (1600) @(posedge clk);
        $display("[%0d ns]  TEST 3 Done — check monitor output above for AUTO REFRESH", $time/1000);

        // -------------------------------------------------------------------
        // TEST 4: Back-to-back write then read
        //
        // Issue a write immediately followed by a read with no added delay.
        // Verifies that the controller correctly returns to IDLE after each
        // operation and accepts the next request.
        // -------------------------------------------------------------------
        $display("[%0d ns]  TEST 4: Back-to-back write then read", $time/1000);
        do_write(22'h000001, 16'h1234);
        do_read (22'h000001, 16'hABCD);
        $display("[%0d ns]  TEST 4 Done", $time/1000);

        // -------------------------------------------------------------------
        repeat (5) @(posedge clk);
        $display("[%0d ns]  All tests complete.", $time/1000);
        $finish;
    end

endmodule
