`timescale 1ns/1ps
// Hardware-Software Co-Verification Testbench for Formal RV32 BIOS + MiniC Showcase App
// Runs the actual MiniC-compiled `examples/minisys_showcase_app.mc` (--opt --rvc) on
// `minisys_rv_top` RTL and verifies:
//   1. Formal BIOS hardware loopback POST, DMEM diagnostic table (0x42494F53), & "BIOS:OK" UART sign-on
//   2. MiniC `main()` initialization, PIC + Dual-Timer setup, & "APP:OK" / "M=0" UART output
//   3. Mode 0 (Four-Function Calculator): UART RX -> interruptServer1 -> RV32M `12 * 8 = 96` -> 7-Seg BCD 0x0096 & "CALC:12*8=96"
//   4. Mode 2 (PWM Electronic Organ): SW=2'b10 -> Note 3 (E4 = 330 Hz) -> DISP_LOW=0x0330 & PWM buzzer wave active
//   5. Mode 3 (Fibonacci & TIMER1 S2 External Pulse Counter): SW={N=10, 2'b11} + S2 button pulse -> DISP_HIGH=0x0110, DISP_LOW=0x0055
module tb_minisys_c_app;
  localparam int UART_DIV = 8; // Fast simulation baudrate (8 clocks/bit)

  logic        clk = 1'b0;
  logic        rst = 1'b1;
  logic [4:0]  btn_in = 5'b00000;
  logic [23:0] sw_in  = 24'h00_0000; // Start in Mode 0 (Calculator)
  wire  [23:0] led_out;
  wire  [7:0]  seg_an_n;
  wire  [7:0]  seg_ca_n;
  wire  [3:0]  keypad_row_n;
  logic [3:0]  keypad_col_n = 4'b1111;
  wire         buzzer_out;
  logic        uart_rx = 1'b1;
  wire         uart_tx;

  always #10 clk = ~clk;

  minisys_rv_top #(
    .SIM_DIRECT_CLK      (1'b1),
    .ENABLE_C            (1'b1),
    .IMEM_INIT_FILE      ("showcase_imem.hex"),
    .DMEM_INIT_FILE      ("showcase_dmem.hex"),
    .DISP_SCAN_DIV       (8),
    .KP_SETTLE_CYCLES    (6),
    .KP_DEBOUNCE_CYCLES  (16),
    .BTN_DEBOUNCE_CYCLES (8),
    .TIMER_US_CYCLES     (4),
    .TIMER_MS_CYCLES     (20),
    .DEFAULT_UART_DIV    (UART_DIV)
  ) dut (
    .fpga_clk     (clk),
    .fpga_rst     (rst),
    .btn_in       (btn_in),
    .sw_in        (sw_in),
    .led_out      (led_out),
    .seg_an_n     (seg_an_n),
    .seg_ca_n     (seg_ca_n),
    .keypad_row_n (keypad_row_n),
    .keypad_col_n (keypad_col_n),
    .buzzer_out   (buzzer_out),
    .uart_rx      (uart_rx),
    .uart_tx      (uart_tx)
  );

  string rx_log = "";

  // Capture all UART TX characters emitted by BIOS and MiniC Showcase App
  initial begin
    logic [7:0] b;
    forever begin
      @(negedge uart_tx);
      repeat (UART_DIV / 2) @(posedge clk);
      if (uart_tx == 1'b0) begin
        for (int i = 0; i < 8; i++) begin
          repeat (UART_DIV) @(posedge clk);
          b[i] = uart_tx;
        end
        repeat (UART_DIV) @(posedge clk);
        rx_log = {rx_log, string'(b)};
      end
    end
  end

  task automatic uart_send_char(input byte ch);
    @(posedge clk);
    uart_rx <= 1'b0;
    repeat (UART_DIV) @(posedge clk);
    for (int i = 0; i < 8; i++) begin
      uart_rx <= ch[i];
      repeat (UART_DIV) @(posedge clk);
    end
    uart_rx <= 1'b1;
    repeat (UART_DIV * 2) @(posedge clk);
  endtask

  task automatic wait_for_substr(input string needle, input int max_cycles = 40000);
    int c = 0;
    while (c < max_cycles) begin
      if (rx_log.len() >= needle.len()) begin
        for (int i = 0; i <= rx_log.len() - needle.len(); i++) begin
          if (rx_log.substr(i, i + needle.len() - 1) == needle) return;
        end
      end
      @(posedge clk);
      c++;
    end
    $display("FAIL: Timeout waiting for UART output '%s' (captured so far: '%s')", needle, rx_log);
    $finish;
  endtask

  initial begin
    int cycles;

    repeat (5) @(posedge clk);
    rst <= 1'b0;

    // 1. Verify Formal BIOS POST & Startup UART Sign-on
    wait_for_substr("BIOS:OK", 30000);
    if (dut.u_dmem.mem[0] !== 32'h4249_4F53 || dut.u_dmem.mem[7] !== 32'h0000_0001) begin
      $display("FAIL: BIOS diagnostic table mismatch (magic=%08x, post=%08x)",
               dut.u_dmem.mem[0], dut.u_dmem.mem[7]);
      $finish;
    end
    $display("[CO-SIM PASS 1] Formal RV32 BIOS POST passed (BIOS_MAGIC=0x42494F53, UART='BIOS:OK')");

    // 2. Verify MiniC Showcase App Boot & Mode 0 Entry
    wait_for_substr("APP:OK", 30000);
    wait_for_substr("M=0", 30000);
    $display("[CO-SIM PASS 2] MiniC Showcase App booted & entered Mode 0 (Calculator)");

    // 3. Test Mode 0 Four-Function Calculator via Interrupts & RV32M Hardware Multiply: 12 * 8 = 96
    uart_send_char("1"); wait_for_substr("K=1", 20000);
    uart_send_char("2"); wait_for_substr("K=2", 20000);
    uart_send_char("C"); wait_for_substr("K=C", 20000);
    uart_send_char("8"); wait_for_substr("K=8", 20000);
    uart_send_char("#"); wait_for_substr("CALC:12*8=96", 30000);

    cycles = 0;
    while (dut.u_peripherals.u_disp.disp_low !== 16'h0096) begin
      @(posedge clk);
      cycles++;
      if (cycles > 10000) begin
        $display("FAIL: Expected 7-Seg DISP_LOW=0x0096, got 0x%04x", dut.u_peripherals.u_disp.disp_low);
        $finish;
      end
    end
    $display("[CO-SIM PASS 3] Mode 0 Calculator verified via ISR1 + RV32M (12 * 8 = 96, DISP_LOW=0x0096)");

    // 4. Test Mode 2 PWM Electronic Organ & TIMER0 Interrupt-Driven Note Synthesis
    sw_in <= 24'h00_0002; // SW1:SW0 = 2'b10 (Mode 2)
    wait_for_substr("M=2", 20000);
    uart_send_char("3");  // Play Note 3 (E4 = 330 Hz)
    wait_for_substr("K=3", 20000);
    cycles = 0;
    while (dut.u_peripherals.u_disp.disp_low !== 16'h0330) begin
      @(posedge clk);
      cycles++;
      if (cycles > 15000) begin
        $display("FAIL: Expected Electronic Organ DISP_LOW=0x0330 (330Hz), got 0x%04x",
                 dut.u_peripherals.u_disp.disp_low);
        $finish;
      end
    end
    if (dut.u_peripherals.pwm_ctrl !== 16'd1795) begin
      $display("FAIL: Expected PWM_CTRL=1795 (0x0703) during organ note, got %0d",
               dut.u_peripherals.pwm_ctrl);
      $finish;
    end
    $display("[CO-SIM PASS 4] Mode 2 PWM Electronic Organ verified (E4 = 330 Hz, DISP_LOW=0x0330, PWM active)");

    // 5. Test Mode 3 Fibonacci (N=10 -> Fib=55) + TIMER1 External S2 Pulse Counter Interrupt
    sw_in <= {17'd0, 5'd10, 2'b11}; // Mode 3, fib_n = 10
    wait_for_substr("M=3", 20000);
    @(posedge clk);
    btn_in[1] <= 1'b1;
    repeat (30) @(posedge clk);
    btn_in[1] <= 1'b0;

    cycles = 0;
    while (dut.u_peripherals.u_disp.disp_low !== 16'h0055 ||
           dut.u_peripherals.u_disp.disp_high !== 16'h0110) begin
      @(posedge clk);
      cycles++;
      if (cycles > 30000) begin
        $display("FAIL: Mode 3 mismatch: DISP_HIGH=0x%04x (exp 0x0110), DISP_LOW=0x%04x (exp 0x0055)",
                 dut.u_peripherals.u_disp.disp_high, dut.u_peripherals.u_disp.disp_low);
        $finish;
      end
    end
    if (dut.u_dmem.mem[5] == 32'd0 || dut.u_dmem.mem[6] == 32'd0) begin
      $display("FAIL: BIOS IRQ0/IRQ1 dispatch counters were not incremented (%0d, %0d)",
               dut.u_dmem.mem[5], dut.u_dmem.mem[6]);
      $finish;
    end
    $display("[CO-SIM PASS 5] Mode 3 Fib(10)=55 & CNT1 S2 pulse interrupt verified (IRQ0=%0d, IRQ1=%0d)",
             dut.u_dmem.mem[5], dut.u_dmem.mem[6]);
    $display("[PERF METRICS] mcycle=%0d, minstret=%0d, IPC=0.%03d, CPI=%0d.%03d",
             dut.u_core.csr.mcycle, dut.u_core.csr.minstret,
             int'((dut.u_core.csr.minstret * 64'd1000) / dut.u_core.csr.mcycle),
             int'(dut.u_core.csr.mcycle / dut.u_core.csr.minstret),
             int'(((dut.u_core.csr.mcycle * 64'd1000) / dut.u_core.csr.minstret) % 64'd1000));

    $display("MINISYS_C_SHOWCASE_COSIM_PASS");
    $finish;
  end
endmodule
