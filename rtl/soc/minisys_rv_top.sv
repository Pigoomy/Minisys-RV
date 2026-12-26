`timescale 1ns/1ps
// Minisys-RV Harvard RISC-V SoC Board Top-Level Module
// Target Board: Minisys FPGA Development Board (Xilinx Artix-7 xc7a100tfgg484-1)
// Features:
//   - 5-stage pipelined RV32IMC + Zicsr + M-Mode Trap/Interrupt Core @ 50 MHz
//   - 64 KiB IMEM BRAM (0x0000_0000 .. 0x0000_FFFF) + 64 KiB DMEM BRAM (0x0000_0000 .. 0x0000_FFFF)
//   - Dual-mode firmware loading: initial BRAM image + self-designed white-box UART Program Loader
//   - Full APB4 peripheral suite (7-Seg, 4x4 Keypad, 2x16b Timer, PWM/Buzzer, UART, WDT, 24b LED, 24b SW, PIC)
module minisys_rv_top #(
  parameter bit    SIM_DIRECT_CLK     = 1'b0, // 0: Artix-7 MMCME2_BASE 100->50MHz; 1: Direct clock for fast sim
  parameter bit    ENABLE_C           = 1'b1,
  parameter string IMEM_INIT_FILE     = "",
  parameter string DMEM_INIT_FILE     = "",
  parameter int    DISP_SCAN_DIV      = 50000,
  parameter int    KP_SETTLE_CYCLES   = 2500,
  parameter int    KP_DEBOUNCE_CYCLES = 500000,
  parameter int    BTN_DEBOUNCE_CYCLES= 250000,
  parameter int    TIMER_US_CYCLES    = 50,
  parameter int    TIMER_MS_CYCLES    = 50000,
  parameter int    DEFAULT_UART_DIV   = 434
)(
  input  logic        fpga_clk,     // Y18: 100 MHz oscillator
  input  logic        fpga_rst,     // P20: S6 active-high reset button
  input  logic [4:0]  btn_in,       // {P2, P4, P5, P1, R1}: S5..S1 cross buttons
  input  logic [23:0] sw_in,        // SW23..SW0 slide switches
  output logic [23:0] led_out,      // {RLD7..0, YLD7..0, GLD7..0} LEDs
  output logic [7:0]  seg_an_n,     // A7..A0 7-seg digit enables (active-low)
  output logic [7:0]  seg_ca_n,     // {DP, CG..CA} 7-seg cathodes (active-low)
  output logic [3:0]  keypad_row_n, // K8..K5 4x4 keypad row scan (active-low)
  input  logic [3:0]  keypad_col_n, // K4..K1 4x4 keypad col sense (active-low)
  output logic        buzzer_out,   // A19 buzzer PWM output
  input  logic        uart_rx,      // Y19 USB-UART RX
  output logic        uart_tx       // V18 USB-UART TX
);
  // =========================================================================
  // 1. Clock Generation (100 MHz -> 50 MHz via Xilinx 7-Series MMCME2_BASE)
  // =========================================================================
  logic sys_clk;
  logic mmcm_locked;

  generate
    if (SIM_DIRECT_CLK) begin : g_sim_clk
      assign sys_clk     = fpga_clk;
      assign mmcm_locked = 1'b1;
    end else begin : g_fpga_mmcm
      logic clk_fb, clk_50m_unbuf;
      MMCME2_BASE #(
        .BANDWIDTH          ("OPTIMIZED"),
        .CLKFBOUT_MULT_F    (10.0),  // 100 MHz * 10 = 1000 MHz VCO
        .CLKIN1_PERIOD      (10.0),  // 100 MHz input
        .CLKOUT0_DIVIDE_F   (20.0),  // 1000 MHz / 20 = 50 MHz sys_clk
        .DIVCLK_DIVIDE      (1),
        .STARTUP_WAIT       ("FALSE")
      ) u_mmcm (
        .CLKOUT0   (clk_50m_unbuf),
        .CLKOUT0B  (),
        .CLKOUT1   (),
        .CLKOUT1B  (),
        .CLKOUT2   (),
        .CLKOUT2B  (),
        .CLKOUT3   (),
        .CLKOUT3B  (),
        .CLKOUT4   (),
        .CLKOUT5   (),
        .CLKOUT6   (),
        .CLKFBOUT  (clk_fb),
        .CLKFBOUTB (),
        .LOCKED    (mmcm_locked),
        .CLKIN1    (fpga_clk),
        .PWRDWN    (1'b0),
        .RST       (fpga_rst),
        .CLKFBIN   (clk_fb)
      );

      BUFG u_bufg_sys (
        .I (clk_50m_unbuf),
        .O (sys_clk)
      );
    end
  endgenerate

  // =========================================================================
  // 2. Reset Synchronization (Async Assert, Clean Synchronous FDRE Output)
  // =========================================================================
  (* ASYNC_REG = "TRUE" *) logic [2:0] sys_rst_sync = 3'b000;
  logic sys_rst_n = 1'b0;
  wire  async_rst = fpga_rst || !mmcm_locked;

  always_ff @(posedge sys_clk or posedge async_rst) begin
    if (async_rst) sys_rst_sync <= 3'b000;
    else           sys_rst_sync <= {sys_rst_sync[1:0], 1'b1};
  end

  // Pure synchronous FDRE output guarantees >=3 active clock cycles of reset
  // after MMCM lock and eliminates all RAMB36E1 REQP-1839 async-reset warnings.
  always_ff @(posedge sys_clk) begin
    sys_rst_n <= sys_rst_sync[2];
  end

  logic wdt_rst_pulse;
  logic loader_active;
  logic core_rst_n = 1'b0;

  always_ff @(posedge sys_clk) begin
    if (!sys_rst_n) core_rst_n <= 1'b0;
    else            core_rst_n <= !(wdt_rst_pulse || loader_active);
  end

  // Synchronize S5 (btn_in[4]) as optional manual hardware programming button
  logic prog_btn_s0, prog_btn_s1;
  always_ff @(posedge sys_clk) begin
    if (!sys_rst_n) begin
      prog_btn_s0 <= 1'b0;
      prog_btn_s1 <= 1'b0;
    end else begin
      prog_btn_s0 <= btn_in[4];
      prog_btn_s1 <= prog_btn_s0;
    end
  end

  // =========================================================================
  // 3. Shared UART Transceiver & Online Program Loader
  // =========================================================================
  logic        uart_rx_valid;
  logic [7:0]  uart_rx_data;
  logic        uart_tx_busy;
  logic        loader_tx_start, periph_tx_start;
  logic [7:0]  loader_tx_data,  periph_tx_data;
  logic [15:0] periph_baud_div;

  wire        mux_tx_start = loader_active ? loader_tx_start : periph_tx_start;
  wire [7:0]  mux_tx_data  = loader_active ? loader_tx_data  : periph_tx_data;
  wire [15:0] mux_baud_div = loader_active ? DEFAULT_UART_DIV[15:0] : periph_baud_div;

  rv_uart_phy u_uart_phy (
    .clk      (sys_clk),
    .rst_n    (sys_rst_n),
    .baud_div (mux_baud_div),
    .rx_pin   (uart_rx),
    .tx_pin   (uart_tx),
    .rx_valid (uart_rx_valid),
    .rx_data  (uart_rx_data),
    .tx_start (mux_tx_start),
    .tx_data  (mux_tx_data),
    .tx_busy  (uart_tx_busy)
  );

  logic        imem_prog_we, dmem_prog_we;
  logic [13:0] prog_waddr;
  logic [31:0] prog_wdata;

  rv_uart_loader u_uart_loader (
    .clk             (sys_clk),
    .rst_n           (sys_rst_n),
    .force_prog_mode (prog_btn_s1),
    .rx_valid        (uart_rx_valid),
    .rx_data         (uart_rx_data),
    .tx_start        (loader_tx_start),
    .tx_data         (loader_tx_data),
    .tx_busy         (uart_tx_busy),
    .loader_active   (loader_active),
    .imem_prog_we    (imem_prog_we),
    .dmem_prog_we    (dmem_prog_we),
    .prog_waddr      (prog_waddr),
    .prog_wdata      (prog_wdata)
  );

  // =========================================================================
  // 4. 5-Stage Pipelined RV32IMC Core + Harvard 64KB IMEM & 64KB DMEM
  // =========================================================================
  logic        i_req, i_ready, i_error;
  logic [31:0] i_addr, i_rdata;
  logic        d_req, d_write, d_ready, d_error;
  logic [31:0] d_addr, d_wdata, d_rdata;
  logic [3:0]  d_wstrb;
  logic [1:0]  d_size;
  logic        irq_timer, irq_external;

  // Trace/retire ports exposed internally for testbench verification
  (* mark_debug = "false" *) logic        retire_valid, retire_rd_we, trap_valid;
  (* mark_debug = "false" *) logic [31:0] retire_pc, retire_insn, retire_next_pc;
  (* mark_debug = "false" *) logic [4:0]  retire_rd;
  (* mark_debug = "false" *) logic [31:0] retire_rd_data, retire_mem_addr;
  (* mark_debug = "false" *) logic [3:0]  retire_mem_rmask, retire_mem_wmask;
  (* mark_debug = "false" *) logic [31:0] retire_mem_rdata, retire_mem_wdata;
  (* mark_debug = "false" *) logic [31:0] trap_pc, trap_cause, trap_tval;
  logic dbg_lu, dbg_mw, dbg_mdw, dbg_red;

  rv_core #(
    .ENABLE_C    (ENABLE_C),
    .RESET_PC    (32'h0000_0000),
    .RESET_MTVEC (32'h0000_0100)
  ) u_core (
    .clk              (sys_clk),
    .rst_n            (core_rst_n),
    .i_req            (i_req),
    .i_addr           (i_addr),
    .i_ready          (i_ready),
    .i_error          (i_error),
    .i_rdata          (i_rdata),
    .d_req            (d_req),
    .d_write          (d_write),
    .d_addr           (d_addr),
    .d_wdata          (d_wdata),
    .d_wstrb          (d_wstrb),
    .d_size           (d_size),
    .d_ready          (d_ready),
    .d_error          (d_error),
    .d_rdata          (d_rdata),
    .irq_external     (irq_external),
    .irq_timer        (irq_timer),
    .irq_software     (1'b0),
    .retire_valid     (retire_valid),
    .retire_pc        (retire_pc),
    .retire_insn      (retire_insn),
    .retire_next_pc   (retire_next_pc),
    .retire_rd_we     (retire_rd_we),
    .retire_rd        (retire_rd),
    .retire_rd_data   (retire_rd_data),
    .retire_mem_addr  (retire_mem_addr),
    .retire_mem_rmask (retire_mem_rmask),
    .retire_mem_wmask (retire_mem_wmask),
    .retire_mem_rdata (retire_mem_rdata),
    .retire_mem_wdata (retire_mem_wdata),
    .trap_valid       (trap_valid),
    .trap_pc          (trap_pc),
    .trap_cause       (trap_cause),
    .trap_tval        (trap_tval),
    .debug_load_use   (dbg_lu),
    .debug_mem_wait   (dbg_mw),
    .debug_muldiv_wait(dbg_mdw),
    .debug_redirect   (dbg_red)
  );

  rv_imem_ram #(
    .WORDS     (16384),
    .INIT_FILE (IMEM_INIT_FILE)
  ) u_imem (
    .clk         (sys_clk),
    .rst_n       (sys_rst_n),
    .req         (i_req),
    .addr        (i_addr),
    .ready       (i_ready),
    .error       (i_error),
    .rdata       (i_rdata),
    .prog_active (loader_active),
    .prog_we     (imem_prog_we),
    .prog_waddr  (prog_waddr),
    .prog_wdata  (prog_wdata)
  );

  logic        dmem_req, dmem_write, dmem_ready, dmem_error;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic [3:0]  dmem_wstrb;

  rv_dmem_ram #(
    .WORDS     (16384),
    .BASE      (32'h0000_0000),
    .INIT_FILE (DMEM_INIT_FILE)
  ) u_dmem (
    .clk         (sys_clk),
    .rst_n       (sys_rst_n),
    .req         (dmem_req),
    .write       (dmem_write),
    .addr        (dmem_addr),
    .wdata       (dmem_wdata),
    .wstrb       (dmem_wstrb),
    .ready       (dmem_ready),
    .error       (dmem_error),
    .rdata       (dmem_rdata),
    .prog_active (loader_active),
    .prog_we     (dmem_prog_we),
    .prog_waddr  (prog_waddr),
    .prog_wdata  (prog_wdata)
  );

  // =========================================================================
  // 5. Data Bus Router + APB4 Peripheral Subsystem
  // =========================================================================
  logic        apb_psel, apb_penable, apb_pwrite, apb_pready, apb_pslverr;
  logic [31:0] apb_paddr, apb_pwdata, apb_prdata;
  logic [3:0]  apb_pstrb;
  logic [1:0]  apb_psize;

  rv_data_bus u_data_bus (
    .clk         (sys_clk),
    .rst_n       (core_rst_n),
    .core_req    (d_req),
    .core_write  (d_write),
    .core_addr   (d_addr),
    .core_wdata  (d_wdata),
    .core_wstrb  (d_wstrb),
    .core_size   (d_size),
    .core_ready  (d_ready),
    .core_error  (d_error),
    .core_rdata  (d_rdata),
    .dmem_req    (dmem_req),
    .dmem_write  (dmem_write),
    .dmem_addr   (dmem_addr),
    .dmem_wdata  (dmem_wdata),
    .dmem_wstrb  (dmem_wstrb),
    .dmem_ready  (dmem_ready),
    .dmem_error  (dmem_error),
    .dmem_rdata  (dmem_rdata),
    .apb_psel    (apb_psel),
    .apb_penable (apb_penable),
    .apb_pwrite  (apb_pwrite),
    .apb_paddr   (apb_paddr),
    .apb_pwdata  (apb_pwdata),
    .apb_pstrb   (apb_pstrb),
    .apb_psize   (apb_psize),
    .apb_pready  (apb_pready),
    .apb_pslverr (apb_pslverr),
    .apb_prdata  (apb_prdata)
  );

  rv_apb_peripherals #(
    .DISP_SCAN_DIV       (DISP_SCAN_DIV),
    .KP_SETTLE_CYCLES    (KP_SETTLE_CYCLES),
    .KP_DEBOUNCE_CYCLES  (KP_DEBOUNCE_CYCLES),
    .BTN_DEBOUNCE_CYCLES (BTN_DEBOUNCE_CYCLES),
    .TIMER_US_CYCLES     (TIMER_US_CYCLES),
    .TIMER_MS_CYCLES     (TIMER_MS_CYCLES),
    .DEFAULT_UART_DIV    (DEFAULT_UART_DIV)
  ) u_peripherals (
    .clk                 (sys_clk),
    .rst_n               (sys_rst_n),
    .psel                (apb_psel),
    .penable             (apb_penable),
    .pwrite              (apb_pwrite),
    .paddr               (apb_paddr),
    .pwdata              (apb_pwdata),
    .pstrb               (apb_pstrb),
    .psize               (apb_psize),
    .pready              (apb_pready),
    .pslverr             (apb_pslverr),
    .prdata              (apb_prdata),
    .loader_active       (loader_active),
    .uart_rx_valid_pulse (uart_rx_valid),
    .uart_rx_byte        (uart_rx_data),
    .uart_tx_start       (periph_tx_start),
    .uart_tx_byte        (periph_tx_data),
    .uart_tx_busy        (uart_tx_busy),
    .uart_baud_div       (periph_baud_div),
    .wdt_rst_pulse       (wdt_rst_pulse),
    .core_irq_timer      (irq_timer),
    .core_irq_external   (irq_external),
    .sw_in               (sw_in),
    .btn_in              (btn_in),
    .led_out             (led_out),
    .seg_an_n            (seg_an_n),
    .seg_ca_n            (seg_ca_n),
    .keypad_row_n        (keypad_row_n),
    .keypad_col_n        (keypad_col_n),
    .buzzer_out          (buzzer_out)
  );
endmodule
