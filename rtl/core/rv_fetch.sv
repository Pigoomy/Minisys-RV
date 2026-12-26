`timescale 1ns/1ps
// Pipelined Instruction Fetch Unit with 3-Word Sliding Prefetch, RVC Halfword Buffer,
// and Fast ID-Stage Early Jump / BTFN Static Branch Prediction Redirect Port.
//   - Sustains 1 instruction/clock (IPC -> 1.0) across aligned 32-bit, 16-bit RVC pairs,
//     and cross-word 32-bit instructions over a 1-cycle synchronous FPGA Block RAM.
//   - Isolates older EX/MEM redirect paths from IMEM BRAM address routing to preserve
//     50 MHz timing slack, while launching short-path ID-stage predicted targets onto
//     IMEM immediately (reducing JAL/C.J/C.JAL & backward loop penalty from 3 bubbles to 1).
module rv_fetch #(
  parameter bit          ENABLE_C = 1'b1,
  parameter logic [31:0] RESET_PC = 32'h0000_0000
)(
  input  logic           clk,
  input  logic           rst_n,
  input  logic           redirect,        // Older EX/MEM/Trap redirect (isolated from BRAM addr)
  input  logic [31:0]    redirect_pc,
  input  logic           id_redirect,     // Fast ID-stage early JAL / BTFN branch redirect
  input  logic [31:0]    id_redirect_pc,
  output logic           req,
  output logic [31:0]    addr,
  input  logic           ready,
  input  logic           error,
  input  logic [31:0]    rdata,
  output logic           valid,
  input  logic           consume,
  output rv_pkg::fetch_t data
);
  logic [31:0] pc;

  // 3-word sliding window anchored at base_pc = {pc[31:2], 2'b00}
  logic        buf0_valid, buf1_valid, buf2_valid;
  logic [31:0] buf0_data,  buf1_data,  buf2_data;
  logic        buf0_err,   buf1_err,   buf2_err;

  // 1-stage in-flight BRAM read tracker
  logic        inflight_valid;
  logic        inflight_kill;
  logic [31:0] inflight_addr;

  wire        misaligned = ENABLE_C ? pc[0] : (|pc[1:0]);
  wire [31:0] base_pc    = {pc[31:2], 2'b00};
  wire [31:0] pc_p4      = base_pc + 32'd4;
  wire [31:0] pc_p8      = base_pc + 32'd8;

  // Merge registered prefetch window with any non-killed BRAM response arriving this cycle
  wire        resp_ok = ready && inflight_valid && !inflight_kill;

  wire        w0_v = buf0_valid || (resp_ok && (inflight_addr == base_pc));
  wire [31:0] w0_d = buf0_valid ? buf0_data : rdata;
  wire        w0_e = buf0_valid ? buf0_err  : error;

  wire        w1_v = buf1_valid || (resp_ok && (inflight_addr == pc_p4));
  wire [31:0] w1_d = buf1_valid ? buf1_data : rdata;
  wire        w1_e = buf1_valid ? buf1_err  : error;

  wire        w2_v = buf2_valid || (resp_ok && (inflight_addr == pc_p8));
  wire [31:0] w2_d = buf2_valid ? buf2_data : rdata;
  wire        w2_e = buf2_valid ? buf2_err  : error;

  // Issue next word read: short ID-stage prediction bypasses directly to IMEM BRAM;
  // older EX/MEM redirects remain strictly registered to protect critical-path WNS.
  wire in_flight_active = inflight_valid && !inflight_kill;
  wire cov0 = buf0_valid || (in_flight_active && (inflight_addr == base_pc));
  wire cov1 = buf1_valid || (in_flight_active && (inflight_addr == pc_p4));
  wire cov2 = buf2_valid || (in_flight_active && (inflight_addr == pc_p8));

  wire        seq_req  = !misaligned && (!cov0 || !cov1 || !cov2);
  wire [31:0] seq_addr = !cov0 ? base_pc : (!cov1 ? pc_p4 : pc_p8);

  assign req  = rst_n && (id_redirect ? 1'b1 : seq_req);
  assign addr = id_redirect ? {id_redirect_pc[31:2], 2'b00} : seq_addr;

  wire [15:0] first_half = pc[1] ? w0_d[31:16] : w0_d[15:0];
  logic       available;

  always_comb begin
    data      = '0;
    data.pc   = pc;
    data.len  = 3'd4;
    available = 1'b0;

    if (misaligned) begin
      available  = 1'b1;
      data.fault = 1'b1;
      data.cause = 32'd0;
      data.tval  = pc;
    end else if (w0_v) begin
      if (w0_e) begin
        available  = 1'b1;
        data.fault = 1'b1;
        data.cause = 32'd1;
        data.tval  = pc;
      end else if (ENABLE_C && (first_half[1:0] != 2'b11)) begin
        available = 1'b1;
        data.len  = 3'd2;
        data.raw  = {16'b0, first_half};
      end else if (!pc[1]) begin
        available = 1'b1;
        data.len  = 3'd4;
        data.raw  = w0_d;
      end else if (w1_v) begin
        available  = 1'b1;
        data.len   = 3'd4;
        data.raw   = {w1_d[15:0], first_half};
        data.fault = w1_e;
        data.cause = 32'd1;
        data.tval  = pc + 32'd2;
      end
    end

    valid = available && !redirect && !id_redirect;
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      pc             <= RESET_PC;
      buf0_valid     <= 1'b0;
      buf1_valid     <= 1'b0;
      buf2_valid     <= 1'b0;
      buf0_data      <= 32'b0;
      buf1_data      <= 32'b0;
      buf2_data      <= 32'b0;
      buf0_err       <= 1'b0;
      buf1_err       <= 1'b0;
      buf2_err       <= 1'b0;
      inflight_valid <= 1'b0;
      inflight_kill  <= 1'b0;
      inflight_addr  <= 32'b0;
    end else if (redirect) begin
      // Older EX/MEM/Trap redirect always overrides ID prediction and kills in-flight BRAM read
      pc             <= redirect_pc;
      buf0_valid     <= 1'b0;
      buf1_valid     <= 1'b0;
      buf2_valid     <= 1'b0;
      inflight_valid <= req;
      inflight_addr  <= addr;
      inflight_kill  <= 1'b1;
    end else if (id_redirect) begin
      // ID predicted redirect already placed {id_redirect_pc[31:2], 2'b00} on IMEM addr this cycle!
      pc             <= id_redirect_pc;
      buf0_valid     <= 1'b0;
      buf1_valid     <= 1'b0;
      buf2_valid     <= 1'b0;
      inflight_valid <= req;
      inflight_addr  <= addr;
      inflight_kill  <= 1'b0;
    end else begin
      inflight_valid <= req;
      inflight_addr  <= addr;
      inflight_kill  <= 1'b0;

      if (available && consume) begin
        logic [31:0] next_pc;
        next_pc = pc + {29'b0, data.len};
        pc <= next_pc;
        if (next_pc[31:2] == pc[31:2]) begin
          buf0_valid <= w0_v; buf0_data <= w0_d; buf0_err <= w0_e;
          buf1_valid <= w1_v; buf1_data <= w1_d; buf1_err <= w1_e;
          buf2_valid <= w2_v; buf2_data <= w2_d; buf2_err <= w2_e;
        end else begin
          buf0_valid <= w1_v; buf0_data <= w1_d; buf0_err <= w1_e;
          buf1_valid <= w2_v; buf1_data <= w2_d; buf1_err <= w2_e;
          buf2_valid <= 1'b0;
        end
      end else begin
        buf0_valid <= w0_v; buf0_data <= w0_d; buf0_err <= w0_e;
        buf1_valid <= w1_v; buf1_data <= w1_d; buf1_err <= w1_e;
        buf2_valid <= w2_v; buf2_data <= w2_d; buf2_err <= w2_e;
      end
    end
  end
endmodule
