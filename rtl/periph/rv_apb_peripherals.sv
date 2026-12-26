`timescale 1ns/1ps
// APB4 Peripheral Subsystem (0xFFFF_FC00 .. 0xFFFF_FFFF)
// Integrates all 8 standard Minisys peripherals + 5-source PIC with byte-lane-accurate
// 16-bit halfword (lhu/lh/sh, MiniC $PORT) and 32-bit word (lw/sw) support:
//   0xFC00 : 8-digit 7-Segment Display
//   0xFC10 : 4x4 Matrix Keypad
//   0xFC20 : Dual 16-bit Timer/Counter CNT0 & CNT1
//   0xFC30 : 16-bit PWM (Buzzer + optional LED mirror)
//   0xFC40 : Runtime UART (shares transceiver with UART Loader when !loader_active)
//   0xFC50 : 16-bit Watchdog Timer (4-cycle CPU reset pulse on timeout)
//   0xFC60 : 24-bit LEDs
//   0xFC70 : 24-bit Slide Switches + 5 Debounced Push Buttons
//   0xFC80 : 5-Source Programmable Interrupt Controller (PIC)
module rv_apb_peripherals #(
  parameter int DISP_SCAN_DIV      = 50000,
  parameter int KP_SETTLE_CYCLES   = 2500,
  parameter int KP_DEBOUNCE_CYCLES = 500000,
  parameter int BTN_DEBOUNCE_CYCLES= 250000,
  parameter int TIMER_US_CYCLES    = 50,
  parameter int TIMER_MS_CYCLES    = 50000,
  parameter int DEFAULT_UART_DIV   = 434
)(
  input  logic        clk,
  input  logic        rst_n,
  // APB4 Slave Interface
  input  logic        psel,
  input  logic        penable,
  input  logic        pwrite,
  input  logic [31:0] paddr,
  input  logic [31:0] pwdata,
  input  logic [3:0]  pstrb,
  input  logic [1:0]  psize,
  output logic        pready,
  output logic        pslverr,
  output logic [31:0] prdata,
  // Shared UART transceiver interface (active when !loader_active)
  input  logic        loader_active,
  input  logic        uart_rx_valid_pulse,
  input  logic [7:0]  uart_rx_byte,
  output logic        uart_tx_start,
  output logic [7:0]  uart_tx_byte,
  input  logic        uart_tx_busy,
  output logic [15:0] uart_baud_div,
  // System / CPU control outputs
  output logic        wdt_rst_pulse,
  output logic        core_irq_timer,
  output logic        core_irq_external,
  // Board physical pins
  input  logic [23:0] sw_in,
  input  logic [4:0]  btn_in,
  output logic [23:0] led_out,
  output logic [7:0]  seg_an_n,
  output logic [7:0]  seg_ca_n,
  output logic [3:0]  keypad_row_n,
  input  logic [3:0]  keypad_col_n,
  output logic        buzzer_out
);
  assign pready = 1'b1;

  wire        apb_fire = psel && penable;
  wire [5:0]  dev_sel  = paddr[9:4]; // 0x00 -> FC00, ..., 0x08 -> FC80
  wire [1:0]  word_idx = paddr[3:2]; // 32-bit word within 16-byte device slot
  wire [2:0]  haddr_lo = {word_idx, 1'b0};
  wire [2:0]  haddr_hi = {word_idx, 1'b1};

  // Halfword write strobes & write data extracted from CPU byte lanes.
  // Reject sub-halfword byte writes (sb) with APB PSLVERR (Store Access Fault).
  wire        bad_write_strobe = pwrite && (pstrb != 4'b0011) && (pstrb != 4'b1100) && (pstrb != 4'b1111);
  wire        we_even  = apb_fire && pwrite && !bad_write_strobe && pstrb[0];
  wire        we_odd   = apb_fire && pwrite && !bad_write_strobe && pstrb[2];
  wire [15:0] wd_even  = pwdata[15:0];
  wire [15:0] wd_odd   = pwdata[31:16];

  // Halfword read-side-effect strobes (only pulse the exact halfword requested!)
  wire        re_even  = apb_fire && !pwrite && (!paddr[1]);
  wire        re_odd   = apb_fire && !pwrite && (paddr[1] || (psize == 2'd2));

  assign pslverr = apb_fire && ((dev_sel > 6'h08) || bad_write_strobe);

  // =========================================================================
  // 1. Synchronize 24-bit Slide Switches & Debounce 5 Push Buttons (0xFC70)
  // =========================================================================
  logic [23:0] sw_sync0, sw_sync1;
  logic [4:0]  btn_sync0, btn_sync1, btn_debounced;
  logic [31:0] btn_cnt [0:4];
  localparam int EFF_BTN_DEB = (BTN_DEBOUNCE_CYCLES < 4) ? 4 : BTN_DEBOUNCE_CYCLES;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      sw_sync0      <= 24'd0;
      sw_sync1      <= 24'd0;
      btn_sync0     <= 5'd0;
      btn_sync1     <= 5'd0;
      btn_debounced <= 5'd0;
      for (int b = 0; b < 5; b++) btn_cnt[b] <= 32'd0;
    end else begin
      sw_sync0  <= sw_in;
      sw_sync1  <= sw_sync0;
      btn_sync0 <= btn_in;
      btn_sync1 <= btn_sync0;
      for (int b = 0; b < 5; b++) begin
        if (btn_sync1[b] == btn_debounced[b]) begin
          btn_cnt[b] <= 32'd0;
        end else if (btn_cnt[b] >= EFF_BTN_DEB - 1) begin
          btn_cnt[b]       <= 32'd0;
          btn_debounced[b] <= btn_sync1[b];
        end else begin
          btn_cnt[b] <= btn_cnt[b] + 32'd1;
        end
      end
    end
  end

  // =========================================================================
  // 2. 8-Digit 7-Segment Display (0xFC00 .. 0xFC04)
  // =========================================================================
  logic [15:0] disp_r_lo, disp_r_hi, disp_r_ctrl;
  rv_periph_disp7seg #(.SCAN_DIV(DISP_SCAN_DIV)) u_disp (
    .clk        (clk),
    .rst_n      (rst_n),
    .we_lo      (dev_sel == 6'h00 && word_idx == 2'd0 && we_even),
    .wdata_lo   (wd_even),
    .we_hi      (dev_sel == 6'h00 && word_idx == 2'd0 && we_odd),
    .wdata_hi   (wd_odd),
    .we_ctrl    (dev_sel == 6'h00 && word_idx == 2'd1 && we_even),
    .wdata_ctrl (wd_even),
    .rdata_lo   (disp_r_lo),
    .rdata_hi   (disp_r_hi),
    .rdata_ctrl (disp_r_ctrl),
    .seg_an_n   (seg_an_n),
    .seg_ca_n   (seg_ca_n)
  );

  // =========================================================================
  // 3. 4x4 Matrix Keypad (0xFC10 .. 0xFC12)
  // =========================================================================
  logic [15:0] kp_r_key, kp_r_stat;
  logic        irq_keypad;
  rv_periph_keypad #(
    .SETTLE_CYCLES   (KP_SETTLE_CYCLES),
    .DEBOUNCE_CYCLES (KP_DEBOUNCE_CYCLES)
  ) u_keypad (
    .clk           (clk),
    .rst_n         (rst_n),
    .read_key_data (dev_sel == 6'h01 && word_idx == 2'd0 && re_even),
    .rdata_key     (kp_r_key),
    .rdata_status  (kp_r_stat),
    .irq_keypad    (irq_keypad),
    .keypad_row_n  (keypad_row_n),
    .keypad_col_n  (keypad_col_n)
  );

  // =========================================================================
  // 4. Dual 16-bit Timer/Counter CNT0 & CNT1 (0xFC20 .. 0xFC26)
  // =========================================================================
  logic [15:0] tmr_r_csr0, tmr_r_csr1, tmr_r_val0, tmr_r_val1;
  logic        irq_timer0, irq_timer1;
  logic        cout0_n_unused, cout1_n_unused;

  rv_periph_timer #(
    .CYCLES_PER_US (TIMER_US_CYCLES),
    .CYCLES_PER_MS (TIMER_MS_CYCLES)
  ) u_timer (
    .clk        (clk),
    .rst_n      (rst_n),
    .pulse0_in  (btn_debounced[0]), // S1 external pulse input for CNT0
    .pulse1_in  (btn_debounced[1]), // S2 external pulse input for CNT1
    .we_csr0    (dev_sel == 6'h02 && word_idx == 2'd0 && we_even),
    .re_csr0    (dev_sel == 6'h02 && word_idx == 2'd0 && re_even),
    .wdata_csr0 (wd_even),
    .rdata_csr0 (tmr_r_csr0),
    .we_val0    (dev_sel == 6'h02 && word_idx == 2'd1 && we_even),
    .wdata_val0 (wd_even),
    .rdata_val0 (tmr_r_val0),
    .we_csr1    (dev_sel == 6'h02 && word_idx == 2'd0 && we_odd),
    .re_csr1    (dev_sel == 6'h02 && word_idx == 2'd0 && re_odd),
    .wdata_csr1 (wd_odd),
    .rdata_csr1 (tmr_r_csr1),
    .we_val1    (dev_sel == 6'h02 && word_idx == 2'd1 && we_odd),
    .wdata_val1 (wd_odd),
    .rdata_val1 (tmr_r_val1),
    .cout0_n    (cout0_n_unused),
    .cout1_n    (cout1_n_unused),
    .irq_timer0 (irq_timer0),
    .irq_timer1 (irq_timer1)
  );

  // =========================================================================
  // 5. 16-bit PWM Controller (0xFC30 .. 0xFC34)
  // =========================================================================
  logic [15:0] pwm_max, pwm_cmp, pwm_ctrl;
  logic [15:0] pwm_cnt;
  logic [7:0]  pwm_psc_cnt;
  logic        pwm_wave;

  assign pwm_wave   = pwm_ctrl[0] && (pwm_cnt <= pwm_cmp);
  assign buzzer_out = pwm_wave;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      pwm_max     <= 16'hFFFF;
      pwm_cmp     <= 16'h7FFF;
      pwm_ctrl    <= 16'h0000;
      pwm_cnt     <= 16'h0000;
      pwm_psc_cnt <= 8'd0;
    end else begin
      if (dev_sel == 6'h03 && word_idx == 2'd0 && we_even) pwm_max  <= wd_even;
      if (dev_sel == 6'h03 && word_idx == 2'd0 && we_odd)  pwm_cmp  <= wd_odd;
      if (dev_sel == 6'h03 && word_idx == 2'd1 && we_even) pwm_ctrl <= wd_even;

      if (!pwm_ctrl[0]) begin
        pwm_cnt     <= 16'd0;
        pwm_psc_cnt <= 8'd0;
      end else if (pwm_psc_cnt >= pwm_ctrl[15:8]) begin
        pwm_psc_cnt <= 8'd0;
        if (pwm_cnt >= pwm_max) pwm_cnt <= 16'd0;
        else                    pwm_cnt <= pwm_cnt + 16'd1;
      end else begin
        pwm_psc_cnt <= pwm_psc_cnt + 8'd1;
      end
    end
  end

  // =========================================================================
  // 6. Runtime UART Registers (0xFC40 .. 0xFC44)
  // =========================================================================
  logic [7:0]  uart_rx_buf;
  logic        uart_rx_rdy;
  logic        uart_rx_ovr;
  logic [15:0] uart_baud_reg;

  assign uart_baud_div = uart_baud_reg;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      uart_rx_buf   <= 8'd0;
      uart_rx_rdy   <= 1'b0;
      uart_rx_ovr   <= 1'b0;
      uart_baud_reg <= DEFAULT_UART_DIV[15:0];
      uart_tx_start <= 1'b0;
      uart_tx_byte  <= 8'd0;
    end else begin
      uart_tx_start <= 1'b0;

      if (!loader_active && uart_rx_valid_pulse) begin
        uart_rx_buf <= uart_rx_byte;
        if (uart_rx_rdy && !(dev_sel == 6'h04 && word_idx == 2'd0 && re_even)) begin
          uart_rx_ovr <= 1'b1;
        end
        uart_rx_rdy <= 1'b1;
      end else if (dev_sel == 6'h04 && word_idx == 2'd0 && re_even) begin
        uart_rx_rdy <= 1'b0;
        uart_rx_ovr <= 1'b0;
      end

      if (!loader_active && dev_sel == 6'h04 && word_idx == 2'd0 && we_even && !uart_tx_busy) begin
        uart_tx_byte  <= wd_even[7:0];
        uart_tx_start <= 1'b1;
      end

      if (dev_sel == 6'h04 && word_idx == 2'd1 && we_even) begin
        uart_baud_reg <= (wd_even < 16'd4) ? 16'd4 : wd_even;
      end
    end
  end

  // =========================================================================
  // 7. 16-bit Watchdog Timer (0xFC50 .. 0xFC52)
  // =========================================================================
  logic [15:0] wdt_cnt;
  logic [15:0] wdt_psc_cnt;
  logic        wdt_en;
  logic        wdt_timeout_flag;
  logic [3:0]  wdt_shift;
  logic [2:0]  wdt_pulse_cnt;

  assign wdt_rst_pulse = (wdt_pulse_cnt != 3'd0);

  wire [15:0] wdt_psc_mask = (16'd1 << wdt_shift) - 16'd1;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      wdt_cnt          <= 16'hFFFF;
      wdt_psc_cnt      <= 16'd0;
      wdt_en           <= 1'b0;
      wdt_timeout_flag <= 1'b0;
      wdt_shift        <= 4'd0;
      wdt_pulse_cnt    <= 3'd0;
    end else begin
      if (wdt_pulse_cnt != 3'd0) begin
        wdt_pulse_cnt <= wdt_pulse_cnt - 3'd1;
      end

      if (dev_sel == 6'h05 && word_idx == 2'd0 && (we_even || we_odd)) begin
        if (we_odd) begin
          wdt_en    <= we_even ? 1'b1 : wd_odd[0];
          if (wd_odd[1]) wdt_timeout_flag <= 1'b0;
          wdt_shift <= wd_odd[11:8];
          if (wd_odd[0] && !wdt_en) begin
            wdt_cnt     <= 16'hFFFF;
            wdt_psc_cnt <= 16'd0;
          end
        end
        if (we_even) begin
          // Writing WDT_FEED reloads 0xFFFF and arms the watchdog
          wdt_cnt     <= 16'hFFFF;
          wdt_psc_cnt <= 16'd0;
          wdt_en      <= 1'b1;
        end
      end else if (wdt_en && !loader_active) begin
        if ((wdt_psc_cnt & wdt_psc_mask) == wdt_psc_mask) begin
          wdt_psc_cnt <= 16'd0;
          if (wdt_cnt == 16'd0) begin
            wdt_cnt          <= 16'hFFFF;
            wdt_pulse_cnt    <= 3'd4; // Exact 4-clock-cycle reset pulse to CPU
            wdt_timeout_flag <= 1'b1;
          end else begin
            wdt_cnt <= wdt_cnt - 16'd1;
          end
        end else begin
          wdt_psc_cnt <= wdt_psc_cnt + 16'd1;
        end
      end
    end
  end

  // =========================================================================
  // 8. 24-bit LEDs (0xFC60 .. 0xFC62)
  // =========================================================================
  logic [15:0] led_low_reg;
  logic [7:0]  led_high_reg;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      led_low_reg  <= 16'h0000;
      led_high_reg <= 8'h00;
    end else begin
      if (dev_sel == 6'h06 && word_idx == 2'd0 && we_even) led_low_reg  <= wd_even;
      if (dev_sel == 6'h06 && word_idx == 2'd0 && we_odd)  led_high_reg <= wd_odd[7:0];
    end
  end

  assign led_out[22:0] = {led_high_reg[6:0], led_low_reg};
  assign led_out[23]   = pwm_ctrl[1] ? pwm_wave : led_high_reg[7];

  // =========================================================================
  // 9. Programmable Interrupt Controller PIC (0xFC80 .. 0xFC88)
  // =========================================================================
  wire        pic_we_even = (dev_sel == 6'h08) && we_even;
  wire        pic_we_odd  = (dev_sel == 6'h08) && we_odd;
  logic [15:0] pic_rdata_lo, pic_rdata_hi;

  rv_pic u_pic (
    .clk               (clk),
    .rst_n             (rst_n),
    .irq_timer0        (irq_timer0),
    .irq_timer1        (irq_timer1),
    .irq_keypad        (irq_keypad),
    .irq_uart_rx       (uart_rx_rdy),
    .btn_debounced     (btn_debounced),
    .we_even           (pic_we_even),
    .haddr_lo          (haddr_lo),
    .wdata_even        (wd_even),
    .we_odd            (pic_we_odd),
    .haddr_hi          (haddr_hi),
    .wdata_odd         (wd_odd),
    .rdata_lo          (pic_rdata_lo),
    .rdata_hi          (pic_rdata_hi),
    .core_irq_timer    (core_irq_timer),
    .core_irq_external (core_irq_external)
  );

  // =========================================================================
  // Central Read Data Multiplexer (returns {odd_halfword, even_halfword})
  // =========================================================================
  logic [15:0] rd_lo, rd_hi;
  always_comb begin
    rd_lo = 16'd0;
    rd_hi = 16'd0;
    case (dev_sel)
      6'h00: begin // 7-Segment Display
        if (word_idx == 2'd0) begin rd_lo = disp_r_lo;   rd_hi = disp_r_hi; end
        if (word_idx == 2'd1) begin rd_lo = disp_r_ctrl; rd_hi = 16'd0;     end
      end
      6'h01: begin // 4x4 Keypad
        if (word_idx == 2'd0) begin rd_lo = kp_r_key;    rd_hi = kp_r_stat; end
      end
      6'h02: begin // Dual Timer
        if (word_idx == 2'd0) begin rd_lo = tmr_r_csr0;  rd_hi = tmr_r_csr1; end
        if (word_idx == 2'd1) begin rd_lo = tmr_r_val0;  rd_hi = tmr_r_val1; end
      end
      6'h03: begin // PWM
        if (word_idx == 2'd0) begin rd_lo = pwm_max;     rd_hi = pwm_cmp; end
        if (word_idx == 2'd1) begin rd_lo = pwm_ctrl;    rd_hi = 16'd0;   end
      end
      6'h04: begin // UART
        if (word_idx == 2'd0) begin
          rd_lo = {8'd0, uart_rx_buf};
          rd_hi = {13'd0, uart_rx_ovr, !uart_tx_busy, uart_rx_rdy};
        end
        if (word_idx == 2'd1) begin
          rd_lo = uart_baud_reg;
          rd_hi = 16'd0;
        end
      end
      6'h05: begin // Watchdog
        if (word_idx == 2'd0) begin
          rd_lo = wdt_cnt;
          rd_hi = {4'd0, wdt_shift, 6'd0, wdt_timeout_flag, wdt_en};
        end
      end
      6'h06: begin // LEDs
        if (word_idx == 2'd0) begin
          rd_lo = led_low_reg;
          rd_hi = {8'd0, led_high_reg};
        end
      end
      6'h07: begin // Switches & Buttons
        if (word_idx == 2'd0) begin
          rd_lo = sw_sync1[15:0];
          rd_hi = {8'd0, sw_sync1[23:16]};
        end
        if (word_idx == 2'd1) begin
          rd_lo = {11'd0, btn_debounced};
          rd_hi = 16'd0;
        end
      end
      6'h08: begin // PIC (supports both 16-bit halfword and 32-bit word reads)
        rd_lo = pic_rdata_lo;
        rd_hi = pic_rdata_hi;
      end
      default: begin
        rd_lo = 16'd0;
        rd_hi = 16'd0;
      end
    endcase
  end

  assign prdata = {rd_hi, rd_lo};
endmodule
