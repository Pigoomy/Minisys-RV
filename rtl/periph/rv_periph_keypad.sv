`timescale 1ns/1ps
// 4x4 Matrix Keypad Scanner & Hardware Debouncer (0xFFFF_FC10 .. 0xFFFF_FC12)
// Rows keypad_row_n[3:0] (K8..K5 = L5, J6, K6, M2) driven active-low one at a time.
// Cols keypad_col_n[3:0] (K4..K1 = K3, L3, J4, K4) pulled high externally, active-low when pressed.
module rv_periph_keypad #(
  parameter int SETTLE_CYCLES   = 2500,   // 50 us row settle @ 50 MHz
  parameter int DEBOUNCE_CYCLES = 500000  // 10 ms debounce @ 50 MHz
)(
  input  logic        clk,
  input  logic        rst_n,
  input  logic        read_key_data, // Pulsed on CPU read of 0xFFFF_FC10 (clears key_valid)
  output logic [15:0] rdata_key,     // 0xFFFF_FC10: {12'd0, key_code}
  output logic [15:0] rdata_status,  // 0xFFFF_FC12: {15'd0, key_valid}
  output logic        irq_keypad,
  output logic [3:0]  keypad_row_n,
  input  logic [3:0]  keypad_col_n
);
  localparam int EFF_SETTLE   = (SETTLE_CYCLES < 4)   ? 4  : SETTLE_CYCLES;
  localparam int EFF_DEBOUNCE = (DEBOUNCE_CYCLES < 8) ? 8  : DEBOUNCE_CYCLES;

  // 2-stage synchronizer on external keypad columns
  logic [3:0] col_sync0, col_sync1;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      col_sync0 <= 4'b1111;
      col_sync1 <= 4'b1111;
    end else begin
      col_sync0 <= keypad_col_n;
      col_sync1 <= col_sync0;
    end
  end

  typedef enum logic [1:0] {
    KP_SCAN           = 2'd0,
    KP_DEBOUNCE_PRESS = 2'd1,
    KP_WAIT_RELEASE   = 2'd2
  } kp_state_t;

  kp_state_t   state;
  logic [1:0]  scan_row;
  logic [1:0]  det_col;
  logic [31:0] timer_cnt;
  logic [3:0]  key_code;
  logic        key_valid;

  assign rdata_key    = {12'd0, key_code};
  assign rdata_status = {15'd0, key_valid};
  assign irq_keypad   = key_valid;

  // Translate (scan_row, det_col) to physical Minisys 4x4 keycap hex value.
  // Hardware PCB header wiring on the physical Minisys board:
  //   - Driven lines keypad_row_n[3:0] = {K8(L5), K7(J6), K6(K6), K5(M2)} map to
  //     the 4 physical keypad columns from left to right (r=3: Left .. r=0: Right);
  //   - Sensed lines keypad_col_n[3:0] = {K4(K3), K3(L3), K2(J4), K1(K4)} map to
  //     the 4 physical keypad rows from top to bottom (c=3: Top .. c=0: Bottom).
  //   Physical Row 0 (c=3): 1(r=3), 2(r=2), 3(r=1), A(r=0)
  //   Physical Row 1 (c=2): 4(r=3), 5(r=2), 6(r=1), B(r=0)
  //   Physical Row 2 (c=1): 7(r=3), 8(r=2), 9(r=1), C(r=0)
  //   Physical Row 3 (c=0): *(r=3), 0(r=2), #(r=1), D(r=0)  (* = 0xE, # = 0xF)
  function automatic logic [3:0] map_keycode(input logic [1:0] r, input logic [1:0] c);
    case ({r, c})
      // Physical Top Row (c = 3): 1, 2, 3, A
      4'b11_11: map_keycode = 4'h1;
      4'b10_11: map_keycode = 4'h2;
      4'b01_11: map_keycode = 4'h3;
      4'b00_11: map_keycode = 4'hA;
      // Physical Row 1 (c = 2): 4, 5, 6, B
      4'b11_10: map_keycode = 4'h4;
      4'b10_10: map_keycode = 4'h5;
      4'b01_10: map_keycode = 4'h6;
      4'b00_10: map_keycode = 4'hB;
      // Physical Row 2 (c = 1): 7, 8, 9, C
      4'b11_01: map_keycode = 4'h7;
      4'b10_01: map_keycode = 4'h8;
      4'b01_01: map_keycode = 4'h9;
      4'b00_01: map_keycode = 4'hC;
      // Physical Bottom Row (c = 0): *(E), 0(0), #(F), D
      4'b11_00: map_keycode = 4'hE; // '*'
      4'b10_00: map_keycode = 4'h0; // '0'
      4'b01_00: map_keycode = 4'hF; // '#'
      4'b00_00: map_keycode = 4'hD; // 'D'
      default:  map_keycode = 4'h0;
    endcase
  endfunction

  always_comb begin
    if (state == KP_WAIT_RELEASE) begin
      keypad_row_n = 4'b0000; // Drive all rows low to check full release
    end else begin
      keypad_row_n = ~(4'b0001 << scan_row);
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state     <= KP_SCAN;
      scan_row  <= 2'd0;
      det_col   <= 2'd0;
      timer_cnt <= 32'd0;
      key_code  <= 4'h0;
      key_valid <= 1'b0;
    end else begin
      if (read_key_data) begin
        key_valid <= 1'b0;
      end

      case (state)
        KP_SCAN: begin
          if (timer_cnt < EFF_SETTLE - 1) begin
            timer_cnt <= timer_cnt + 32'd1;
          end else begin
            timer_cnt <= 32'd0;
            if (col_sync1 != 4'b1111) begin
              if      (!col_sync1[0]) det_col <= 2'd0;
              else if (!col_sync1[1]) det_col <= 2'd1;
              else if (!col_sync1[2]) det_col <= 2'd2;
              else                    det_col <= 2'd3;
              state <= KP_DEBOUNCE_PRESS;
            end else begin
              scan_row <= scan_row + 2'd1;
            end
          end
        end
        KP_DEBOUNCE_PRESS: begin
          if (col_sync1[det_col]) begin
            // Bounced back high -> return to scanning
            timer_cnt <= 32'd0;
            state     <= KP_SCAN;
          end else if (timer_cnt >= EFF_DEBOUNCE - 1) begin
            timer_cnt <= 32'd0;
            key_code  <= map_keycode(scan_row, det_col);
            key_valid <= 1'b1;
            state     <= KP_WAIT_RELEASE;
          end else begin
            timer_cnt <= timer_cnt + 32'd1;
          end
        end
        KP_WAIT_RELEASE: begin
          if (col_sync1 != 4'b1111) begin
            timer_cnt <= 32'd0;
          end else if (timer_cnt >= EFF_DEBOUNCE - 1) begin
            timer_cnt <= 32'd0;
            scan_row  <= scan_row + 2'd1;
            state     <= KP_SCAN;
          end else begin
            timer_cnt <= timer_cnt + 32'd1;
          end
        end
        default: state <= KP_SCAN;
      endcase
    end
  end
endmodule
