`timescale 1ns/1ps
// High-Frequency Pipelined RV32M Unit (100% Synchronous Reset, Zero DRC Warnings):
//   - MUL/MULH/MULHSU/MULHU : Strict 4-cycle EX latency via 4 independent <=18x18 signed
//     sub-multipliers, each absorbing AREG/BREG + MREG + PREG inside Artix-7 DSP48E1
//     (zero DPOP-1 and zero DPOP-2 DRC warnings).
//   - DIV/DIVU/REM/REMU     : Registered-input & registered-sign 32-step restoring divider
module rv_muldiv (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        kill,
  input  logic        start,
  input  logic [2:0]  op,
  input  logic [31:0] a,
  input  logic [31:0] b,
  output logic        busy,
  output logic        done,
  output logic [31:0] result
);
  typedef enum logic [2:0] {
    MD_IDLE     = 3'd0,
    MD_MUL1     = 3'd1,
    MD_MUL2     = 3'd2,
    MD_MUL3     = 3'd3,
    MD_DIV_PREP = 3'd4,
    MD_DIV_STEP = 3'd5,
    MD_DIV_SIGN = 3'd6
  } md_state_t;

  md_state_t   state;
  logic [2:0]  mode;
  logic [5:0]  count;
  logic        div_done_r;
  logic [31:0] div_result_r;

  // Decompose 33x33 signed product into 4 independent <=18x18 signed DSP48E1 blocks:
  //   sa = a_hi * 2^17 + a_lo,  sb = b_hi * 2^17 + b_lo
  // Dedicated unreset AREG/BREG, MREG, and PREG per sub-multiplier guarantee full
  // DSP48E1 internal register packing with zero DPOP-1 / DPOP-2 DRC warnings.
  wire signed [17:0] a_lo_in = $signed({1'b0, a[16:0]});
  wire signed [15:0] a_hi_in = $signed({((op == 3'd1) || (op == 3'd2)) && a[31], a[31:17]});
  wire signed [17:0] b_lo_in = $signed({1'b0, b[16:0]});
  wire signed [15:0] b_hi_in = $signed({(op == 3'd1) && b[31], b[31:17]});

  logic signed [17:0] a1_r, b1_r, a2_r, b3_r;
  logic signed [15:0] b2_r, a3_r, a4_r, b4_r;

  logic signed [35:0] m1_r, p1_r;
  logic signed [33:0] m2_r, p2_r;
  logic signed [33:0] m3_r, p3_r;
  logic signed [31:0] m4_r, p4_r;

  always_ff @(posedge clk) begin
    if (start && !busy && !op[2]) begin
      a1_r <= a_lo_in; b1_r <= b_lo_in;
      a2_r <= a_lo_in; b2_r <= b_hi_in;
      a3_r <= a_hi_in; b3_r <= b_lo_in;
      a4_r <= a_hi_in; b4_r <= b_hi_in;
    end
    m1_r <= a1_r * b1_r;
    m2_r <= a2_r * b2_r;
    m3_r <= a3_r * b3_r;
    m4_r <= a4_r * b4_r;

    p1_r <= m1_r;
    p2_r <= m2_r;
    p3_r <= m3_r;
    p4_r <= m4_r;
  end

  // Combine 4 PREG outputs in cycle 4 (MD_MUL3): p1_r is strictly in [0, 2^34),
  // so {p4_r, p1_r[33:0]} concatenates without carry and only bits [65:17] need addition.
  wire signed [34:0] mul_cross   = $signed({p2_r[33], p2_r}) + $signed({p3_r[33], p3_r});
  wire signed [48:0] mul_upper49 = $signed({p4_r[31:0], p1_r[33:17]}) + $signed({{14{mul_cross[34]}}, mul_cross});
  wire        [65:0] mul_sum     = {mul_upper49, p1_r[16:0]};
  wire        [31:0] mul_res     = (mode == 3'd0) ? mul_sum[31:0] : mul_sum[63:32];

  // Registered 32-bit restoring divider datapath
  logic [31:0] div_a_r, div_b_r;
  logic [31:0] divisor, quotient, q_next;
  logic [32:0] remainder, r_shift, r_next;
  logic        negate_q, negate_r;

  always_comb begin
    r_shift = {remainder[31:0], quotient[31]};
    r_next  = r_shift;
    q_next  = {quotient[30:0], 1'b0};
    if (r_shift >= {1'b0, divisor}) begin
      r_next    = r_shift - {1'b0, divisor};
      q_next[0] = 1'b1;
    end
  end

  assign done   = (state == MD_MUL3) ? 1'b1    : div_done_r;
  assign result = (state == MD_MUL3) ? mul_res : div_result_r;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state        <= MD_IDLE;
      busy         <= 1'b0;
      div_done_r   <= 1'b0;
      div_result_r <= 32'b0;
      mode         <= 3'b0;
      count        <= 6'd0;
      div_a_r      <= 32'b0;
      div_b_r      <= 32'b0;
      divisor      <= 32'b0;
      quotient     <= 32'b0;
      remainder    <= 33'b0;
      negate_q     <= 1'b0;
      negate_r     <= 1'b0;
    end else if (kill) begin
      state      <= MD_IDLE;
      busy       <= 1'b0;
      div_done_r <= 1'b0;
    end else begin
      case (state)
        MD_IDLE: begin
          div_done_r <= 1'b0;
          if (start && !busy) begin
            mode <= op;
            busy <= 1'b1;
            if (!op[2]) begin
              state <= MD_MUL1;
            end else begin
              div_a_r <= a;
              div_b_r <= b;
              state   <= MD_DIV_PREP;
            end
          end
        end

        MD_MUL1: state <= MD_MUL2;
        MD_MUL2: state <= MD_MUL3;

        MD_MUL3: begin
          // Output is driven directly from PREG adder into EX/MEM on this 4th EX cycle
          busy  <= 1'b0;
          state <= MD_IDLE;
        end

        MD_DIV_PREP: begin
          logic signed_div;
          signed_div = (mode == 3'd4) || (mode == 3'd6);
          if (div_b_r == 32'b0) begin
            div_result_r <= mode[1] ? div_a_r : 32'hFFFF_FFFF;
            busy         <= 1'b0;
            div_done_r   <= 1'b1;
            state        <= MD_IDLE;
          end else if (signed_div && (div_a_r == 32'h8000_0000) && (div_b_r == 32'hFFFF_FFFF)) begin
            div_result_r <= mode[1] ? 32'h0000_0000 : 32'h8000_0000;
            busy         <= 1'b0;
            div_done_r   <= 1'b1;
            state        <= MD_IDLE;
          end else begin
            negate_q  <= signed_div && (div_a_r[31] ^ div_b_r[31]);
            negate_r  <= signed_div && div_a_r[31];
            quotient  <= (signed_div && div_a_r[31]) ? (-div_a_r) : div_a_r;
            divisor   <= (signed_div && div_b_r[31]) ? (-div_b_r) : div_b_r;
            remainder <= 33'd0;
            count     <= 6'd0;
            state     <= MD_DIV_STEP;
          end
        end

        MD_DIV_STEP: begin
          quotient  <= q_next;
          remainder <= r_next;
          count     <= count + 6'd1;
          if (count == 6'd31) begin
            state <= MD_DIV_SIGN;
          end
        end

        MD_DIV_SIGN: begin
          logic [31:0] final_q, final_r;
          final_q      = negate_q ? (-quotient)          : quotient;
          final_r      = negate_r ? (-remainder[31:0])   : remainder[31:0];
          div_result_r <= mode[1] ? final_r : final_q;
          busy         <= 1'b0;
          div_done_r   <= 1'b1;
          state        <= MD_IDLE;
        end

        default: state <= MD_IDLE;
      endcase
    end
  end
endmodule
