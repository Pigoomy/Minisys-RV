`timescale 1ns/1ps
// 8-Digit Common-Anode 7-Segment Display Controller (0xFFFF_FC00 .. 0xFFFF_FC04)
// Active-low digit anodes seg_an_n[7:0] (A7..A0) and active-low cathodes seg_ca_n[7:0] ({DP,CG..CA}).
module rv_periph_disp7seg #(
  parameter int SCAN_DIV = 50000 // 1 ms per digit @ 50 MHz (125 Hz full-frame refresh)
)(
  input  logic        clk,
  input  logic        rst_n,
  input  logic        we_lo,     // Write 0xFFFF_FC00 (DISP_LOW)
  input  logic [15:0] wdata_lo,
  input  logic        we_hi,     // Write 0xFFFF_FC02 (DISP_HIGH)
  input  logic [15:0] wdata_hi,
  input  logic        we_ctrl,   // Write 0xFFFF_FC04 (DISP_CTRL: [15:8]=enable, [7:0]=dp)
  input  logic [15:0] wdata_ctrl,
  output logic [15:0] rdata_lo,
  output logic [15:0] rdata_hi,
  output logic [15:0] rdata_ctrl,
  output logic [7:0]  seg_an_n,
  output logic [7:0]  seg_ca_n
);
  logic [15:0] disp_low;
  logic [15:0] disp_high;
  logic [15:0] disp_ctrl;

  assign rdata_lo   = disp_low;
  assign rdata_hi   = disp_high;
  assign rdata_ctrl = disp_ctrl;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      disp_low  <= 16'h0000;
      disp_high <= 16'h0000;
      disp_ctrl <= 16'hFF00; // Enable all 8 digits by default, decimal points off
    end else begin
      if (we_lo)   disp_low  <= wdata_lo;
      if (we_hi)   disp_high <= wdata_hi;
      if (we_ctrl) disp_ctrl <= wdata_ctrl;
    end
  end

  localparam int EFF_DIV = (SCAN_DIV < 2) ? 2 : SCAN_DIV;
  logic [31:0] scan_cnt;
  logic [2:0]  digit_idx;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      scan_cnt  <= 32'd0;
      digit_idx <= 3'd0;
    end else if (scan_cnt >= EFF_DIV - 1) begin
      scan_cnt  <= 32'd0;
      digit_idx <= digit_idx + 3'd1;
    end else begin
      scan_cnt <= scan_cnt + 32'd1;
    end
  end

  wire [31:0] all_nibbles = {disp_high, disp_low};
  wire [3:0]  cur_hex     = all_nibbles[digit_idx * 4 +: 4];
  wire        cur_en      = disp_ctrl[8 + digit_idx];
  wire        cur_dp      = disp_ctrl[digit_idx];

  logic [6:0] seg7_n; // {CG, CF, CE, CD, CC, CB, CA}, 0 = lit
  always_comb begin
    case (cur_hex)
      4'h0: seg7_n = 7'b100_0000;
      4'h1: seg7_n = 7'b111_1001;
      4'h2: seg7_n = 7'b010_0100;
      4'h3: seg7_n = 7'b011_0000;
      4'h4: seg7_n = 7'b001_1001;
      4'h5: seg7_n = 7'b001_0010;
      4'h6: seg7_n = 7'b000_0010;
      4'h7: seg7_n = 7'b111_1000;
      4'h8: seg7_n = 7'b000_0000;
      4'h9: seg7_n = 7'b001_0000;
      4'hA: seg7_n = 7'b000_1000;
      4'hB: seg7_n = 7'b000_0011;
      4'hC: seg7_n = 7'b100_0110;
      4'hD: seg7_n = 7'b010_0001;
      4'hE: seg7_n = 7'b000_0110;
      4'hF: seg7_n = 7'b000_1110;
      default: seg7_n = 7'b111_1111;
    endcase
  end

  always_comb begin
    if (cur_en) begin
      seg_an_n = ~(8'b0000_0001 << digit_idx);
      seg_ca_n = {~cur_dp, seg7_n};
    end else begin
      seg_an_n = 8'hFF;
      seg_ca_n = 8'hFF;
    end
  end
endmodule
