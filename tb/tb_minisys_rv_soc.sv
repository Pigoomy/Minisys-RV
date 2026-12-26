`timescale 1ns/1ps
// End-to-End Self-Checking SystemVerilog Testbench for Minisys-RV SoC
// Tests:
//   1. Mode A Boot from BRAM + RV32IMC (including cross-word compressed fetch) + Zicsr
//   2. DMEM narrow/word accesses + Unmapped Load Access Fault trap recovery
//   3. All MMIO peripherals: 24b Switches, 24b LEDs, 8-digit 7-Seg, PWM Buzzer,
//      Timer0 Interrupt via PIC, 4x4 Matrix Keypad scan/debounce/Interrupt via PIC, Runtime UART TX
//   4. Mode B Live White-Box UART Online Program Loader (NAK check, DMEM load, IMEM load, Boot)
//   5. 16-bit Watchdog Timer timeout (exact 4-cycle CPU reset pulse) & post-WDT reboot detection
module tb_minisys_rv_soc;
  localparam int UART_DIV = 8; // Fast baud divisor (8 clocks/bit) for simulation

  logic        clk = 1'b0;
  logic        rst = 1'b1;
  logic [4:0]  btn_in = 5'b00000;
  logic [23:0] sw_in  = 24'h5A_1234;
  wire  [23:0] led_out;
  wire  [7:0]  seg_an_n;
  wire  [7:0]  seg_ca_n;
  wire  [3:0]  keypad_row_n;
  logic [3:0]  keypad_col_n;
  wire         buzzer_out;
  logic        uart_rx = 1'b1;
  wire         uart_tx;

  // 50 MHz direct simulation clock (20 ns period)
  always #10 clk = ~clk;

  // Simulate pressing physical Key 'C' (scan_row 0 = K5/M2, det_col 1 = K2/J4) when keypad_press_en == 1
  logic keypad_press_en = 1'b0;
  always_comb begin
    keypad_col_n = 4'b1111;
    if (keypad_press_en && (keypad_row_n[0] == 1'b0)) begin
      keypad_col_n[1] = 1'b0;
    end
  end

  minisys_rv_top #(
    .SIM_DIRECT_CLK      (1'b1),
    .ENABLE_C            (1'b1),
    .IMEM_INIT_FILE      ("fw_sim_imem.hex"),
    .DMEM_INIT_FILE      ("fw_sim_dmem.hex"),
    .DISP_SCAN_DIV       (8),
    .KP_SETTLE_CYCLES    (6),
    .KP_DEBOUNCE_CYCLES  (16),
    .BTN_DEBOUNCE_CYCLES (8),
    .TIMER_US_CYCLES     (4),
    .TIMER_MS_CYCLES     (16),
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

  // =========================================================================
  // UART 8N1 Host BFM Tasks & Background Byte Capture Queue
  // =========================================================================
  byte unsigned rx_queue[$];

  // Background monitor capturing every 8N1 byte transmitted by DUT on uart_tx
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
        if (uart_tx !== 1'b1) begin
          $display("FAIL: UART TX framing error (missing stop bit)");
          $finish;
        end
        rx_queue.push_back(b);
      end
    end
  end

  task automatic uart_send_byte(input logic [7:0] data);
    // Start bit
    @(posedge clk);
    uart_rx <= 1'b0;
    repeat (UART_DIV) @(posedge clk);
    // 8 data bits LSB first
    for (int i = 0; i < 8; i++) begin
      uart_rx <= data[i];
      repeat (UART_DIV) @(posedge clk);
    end
    // Stop bit + 1 idle bit guard
    uart_rx <= 1'b1;
    repeat (UART_DIV + 2) @(posedge clk);
  endtask

  task automatic uart_wait_byte(output logic [7:0] data, input int max_cycles = 50000);
    int waited = 0;
    while (rx_queue.size() == 0) begin
      @(posedge clk);
      waited++;
      if (waited > max_cycles) begin
        $display("FAIL: Timeout waiting for UART TX byte from SoC");
        $finish;
      end
    end
    data = rx_queue.pop_front();
  endtask

  task automatic loader_send_frame(
    input logic [7:0]  cmd,
    input logic [15:0] start_word,
    input logic [31:0] words[],
    input bit          corrupt_csum,
    output logic [7:0] resp
  );
    int unsigned n = words.size();
    logic [15:0] csum = 16'd0;
    byte unsigned payload[$];

    payload.push_back(cmd);
    payload.push_back(start_word[7:0]);
    payload.push_back(start_word[15:8]);
    payload.push_back(n[7:0]);
    payload.push_back(n[15:8]);
    for (int i = 0; i < n; i++) begin
      payload.push_back(words[i][7:0]);
      payload.push_back(words[i][15:8]);
      payload.push_back(words[i][23:16]);
      payload.push_back(words[i][31:24]);
    end
    foreach (payload[idx]) csum = csum + {8'd0, payload[idx]};
    if (corrupt_csum) csum = csum ^ 16'hFFFF;

    // 4-byte Magic header: 0x55, 0xAA, 'R', 'V'
    uart_send_byte(8'h55);
    uart_send_byte(8'hAA);
    uart_send_byte(8'h52);
    uart_send_byte(8'h56);
    foreach (payload[idx]) uart_send_byte(payload[idx]);
    uart_send_byte(csum[7:0]);
    uart_send_byte(csum[15:8]);

    uart_wait_byte(resp, 50000);
  endtask

  // =========================================================================
  // Monitor Watchdog 4-Cycle Pulse Width
  // =========================================================================
  int wdt_pulse_seen_cycles = 0;
  always @(posedge clk) begin
    if (!rst && dut.wdt_rst_pulse) begin
      wdt_pulse_seen_cycles <= wdt_pulse_seen_cycles + 1;
    end
  end

  // =========================================================================
  // Main Test Sequence
  // =========================================================================
  logic [31:0] fw_b_mem [0:63];
  logic [31:0] fw_b_words[];
  logic [31:0] dmem_patch[];
  logic [31:0] empty_words[];

  initial begin
    int cycles;
    int pwm_high, pwm_total;
    logic [7:0] seen_digits;
    logic [7:0] rx_b;
    int fw_b_len;
    int fd;

    // Load Firmware B words for Mode B UART Loader test
    for (int i = 0; i < 64; i++) fw_b_mem[i] = 32'hFFFF_FFFF;
    $readmemh("fw_uart_imem.hex", fw_b_mem);
    fw_b_len = 0;
    while (fw_b_len < 64 && fw_b_mem[fw_b_len] !== 32'hFFFF_FFFF) fw_b_len++;
    if (fw_b_len == 0) begin
      $display("FAIL: Could not load fw_uart_imem.hex");
      $fatal(1);
    end
    fw_b_words = new[fw_b_len];
    for (int i = 0; i < fw_b_len; i++) fw_b_words[i] = fw_b_mem[i];

    // Release external reset
    repeat (5) @(posedge clk);
    rst <= 1'b0;

    // 1. Wait for Firmware A to write initial switch value 24'h5A_1234 to LEDs
    cycles = 0;
    while (led_out !== 24'h5A_1234) begin
      @(posedge clk);
      cycles++;
      if (cycles > 5000) begin
        $display("FAIL: Timeout waiting for Firmware A initial LED output (got %06x)", led_out);
        $finish;
      end
    end
    $display("[PASS 1] Mode A booted, RV32IMC + DMEM + SW->LED verified (led_out = 0x%06x)", led_out);

    // 2. Inject 4x4 Matrix Keypad Key 'C' press while checking 7-Seg scanning & PWM wave
    keypad_press_en <= 1'b1;
    pwm_high    = 0;
    pwm_total   = 0;
    seen_digits = 8'h00;
    for (int c = 0; c < 100; c++) begin
      @(posedge clk);
      if (dut.u_peripherals.pwm_ctrl[0]) begin
        pwm_total++;
        if (buzzer_out) pwm_high++;
      end
      for (int d = 0; d < 8; d++) begin
        if (seg_an_n[d] == 1'b0) begin
          seen_digits[d] = 1'b1;
          // Digit 0 must display '4' (7'b001_1001 = 7'h19)
          if (d == 0 && seg_ca_n[6:0] !== 7'b001_1001) begin
            $display("FAIL: 7-Seg digit 0 segment mismatch: %07b", seg_ca_n[6:0]);
            $finish;
          end
        end
      end
    end
    if (seen_digits !== 8'hFF) begin
      $display("FAIL: Not all 8 digits scanned on 7-seg (seen=%08b)", seen_digits);
      $fatal(1);
    end
    if (pwm_total < 20 || pwm_high == 0 || pwm_high == pwm_total) begin
      $display("FAIL: PWM buzzer output did not toggle at 40%% duty (high=%0d/%0d)", pwm_high, pwm_total);
      $fatal(1);
    end
    $display("[PASS 2] 8-digit 7-Seg multiplexer & PWM Buzzer duty cycle (%0d/%0d) verified", pwm_high, pwm_total);

    // 3. Wait for Keypad IRQ + Timer0 IRQ + Access Fault recovery -> led_out == 24'hA5_1234 & UART TX == 'L'
    cycles = 0;
    while (led_out !== 24'hA5_1234) begin
      @(posedge clk);
      cycles++;
      if (cycles == 120) keypad_press_en <= 1'b0; // Release key cleanly
      if (cycles > 10000) begin
        $display("FAIL: Timeout waiting for Mode A interrupt/exception completion (led_out=0x%06x)", led_out);
        $finish;
      end
    end
    keypad_press_en <= 1'b0;
    uart_wait_byte(rx_b, 5000);
    if (rx_b !== 8'h4C) begin
      $display("FAIL: Expected runtime UART TX 'L' (0x4C) from Keypad ISR, got 0x%02x", rx_b);
      $fatal(1);
    end
    $display("[PASS 3] Load Fault Trap + Timer0 IRQ + 4x4 Keypad IRQ via PIC + Runtime UART TX ('L') verified");

    // 4. Test Live UART Online Program Loader (Mode B)
    dmem_patch = new[1];
    dmem_patch[0] = 32'hCAFE_BEEF;

    // 4a. Intentionally corrupted checksum -> must reply NAK (0x15)
    loader_send_frame(8'h02, 16'd0, dmem_patch, 1'b1, rx_b);
    if (rx_b !== 8'h15) begin
      $display("FAIL: Expected NAK (0x15) on bad checksum, got 0x%02x", rx_b);
      $fatal(1);
    end

    // 4b. Valid DMEM reprogramming frame -> must reply ACK (0x06)
    loader_send_frame(8'h02, 16'd0, dmem_patch, 1'b0, rx_b);
    if (rx_b !== 8'h06) begin
      $display("FAIL: Expected ACK (0x06) on DMEM load, got 0x%02x", rx_b);
      $fatal(1);
    end

    // 4c. Valid IMEM reprogramming frame (Firmware B) -> must reply ACK (0x06)
    loader_send_frame(8'h01, 16'd0, fw_b_words, 1'b0, rx_b);
    if (rx_b !== 8'h06) begin
      $display("FAIL: Expected ACK (0x06) on IMEM load, got 0x%02x", rx_b);
      $fatal(1);
    end

    // 4d. Boot command (Cmd = 0x03) -> must reply ACK (0x06) and release CPU!
    empty_words = new[0];
    loader_send_frame(8'h03, 16'd0, empty_words, 1'b0, rx_b);
    if (rx_b !== 8'h06) begin
      $display("FAIL: Expected ACK (0x06) on Boot command, got 0x%02x", rx_b);
      $fatal(1);
    end
    $display("[PASS 4] Self-designed UART Online Program Loader (NAK/DMEM/IMEM/BOOT) verified");

    // 5. Verify Firmware B boots, reads reprogrammed DMEM (0xBEEF), arms Watchdog -> 24'h77_BEEF
    cycles = 0;
    while (led_out !== 24'h77_BEEF) begin
      @(posedge clk);
      cycles++;
      if (cycles > 5000) begin
        $display("FAIL: Timeout waiting for Firmware B initial boot (led_out=0x%06x)", led_out);
        $finish;
      end
    end
    $display("[PASS 5] Reprogrammed Firmware B booted live & armed Watchdog (led_out=0x%06x)", led_out);

    // 6. Wait for 16-bit Watchdog countdown (65536 cycles) -> 4-cycle CPU reset -> 24'hFF_BEEF
    cycles = 0;
    while (led_out !== 24'hFF_BEEF) begin
      @(posedge clk);
      cycles++;
      if (cycles > 80000) begin
        $display("FAIL: Timeout waiting for Watchdog reset & post-WDT reboot (led_out=0x%06x)", led_out);
        $finish;
      end
    end
    if (wdt_pulse_seen_cycles !== 4) begin
      $display("FAIL: Expected exact 4-cycle Watchdog reset pulse, saw %0d cycles", wdt_pulse_seen_cycles);
      $fatal(1);
    end
    $display("[PASS 6] Watchdog 16-bit timeout, exact 4-cycle CPU reset, and reboot recovery verified");

    $display("MINISYS_RV_SOC_PASS");
    $finish;
  end
endmodule
