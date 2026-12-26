`timescale 1ns/1ps
// Priority: reset > kill > advance > hold. Invalid payloads never cause effects.
// Synchronous reset aligns with Xilinx 7-Series FDRE best practices (zero REQP-1839).
module rv_pipe_reg #(parameter int WIDTH = 1)(
  input  logic             clk,
  input  logic             rst_n,
  input  logic             kill,
  input  logic             advance,
  input  logic             in_valid,
  input  logic [WIDTH-1:0] in_data,
  output logic             out_valid,
  output logic [WIDTH-1:0] out_data
);
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      out_valid <= 1'b0;
      out_data  <= '0;
    end else if (kill) begin
      out_valid <= 1'b0;
    end else if (advance) begin
      out_valid <= in_valid;
      out_data  <= in_data;
    end
  end
endmodule

module rv_if_id(
  input  logic           clk, rst_n, kill, advance, in_valid,
  input  rv_pkg::fetch_t in_data,
  output logic           out_valid,
  output rv_pkg::fetch_t out_data
);
  rv_pipe_reg #($bits(rv_pkg::fetch_t)) r(.*);
endmodule

module rv_id_ex(
  input  logic             clk, rst_n, kill, advance, in_valid,
  input  rv_pkg::execute_t in_data,
  input  logic [31:0]      forwarded1, forwarded2,
  output logic             out_valid,
  output rv_pkg::execute_t out_data
);
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      out_valid <= 1'b0;
      out_data  <= '0;
    end else if (kill) begin
      out_valid <= 1'b0;
    end else if (advance) begin
      out_valid <= in_valid;
      out_data  <= in_data;
    end else if (out_valid) begin
      // A WB value may disappear while EX waits for memory or division.
      // Capture forwarded operands during holds so that it is not lost.
      out_data.v1 <= forwarded1;
      out_data.v2 <= forwarded2;
    end
  end
endmodule

module rv_ex_mem(
  input  logic            clk, rst_n, kill, advance, in_valid,
  input  rv_pkg::memory_t in_data,
  output logic            out_valid,
  output rv_pkg::memory_t out_data
);
  rv_pipe_reg #($bits(rv_pkg::memory_t)) r(.*);
endmodule

module rv_mem_wb(
  input  logic               clk, rst_n, kill, advance, in_valid,
  input  rv_pkg::writeback_t in_data,
  output logic               out_valid,
  output rv_pkg::writeback_t out_data
);
  rv_pipe_reg #($bits(rv_pkg::writeback_t)) r(.*);
endmodule
