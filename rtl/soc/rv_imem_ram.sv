`timescale 1ns/1ps
// 64 KiB (16384 x 32-bit) Pipelined Harvard Instruction Memory (IMEM)
// Infers pure Single-Port Xilinx Block RAM (16 x RAMB36E1 on Artix-7) with
// 1-word-per-clock continuous pipelined read throughput (200 MB/s @ 50 MHz).
module rv_imem_ram #(
  parameter int WORDS = 16384,
  parameter string INIT_FILE = ""
)(
  input  logic        clk,
  input  logic        rst_n,
  // CPU instruction fetch port (1-cycle pipelined read: req/addr on T -> ready/rdata on T+1)
  input  logic        req,
  input  logic [31:0] addr,
  output logic        ready,
  output logic        error,
  output logic [31:0] rdata,
  // UART Program Loader write port (active only while CPU is held in reset)
  input  logic        prog_active,
  input  logic        prog_we,
  input  logic [13:0] prog_waddr,
  input  logic [31:0] prog_wdata
);
  localparam int ADDR_WIDTH = (WORDS > 1) ? $clog2(WORDS) : 1;

  (* ram_style = "block" *) logic [31:0] mem [0:WORDS-1];
  logic [31:0] rom_q;

  initial begin
    if (INIT_FILE != "") begin
      $readmemh(INIT_FILE, mem);
    end
  end

  wire [31:0] word_index = addr >> 2;
  wire        addr_bad   = (addr[1:0] != 2'b00) || (word_index >= WORDS);
  wire [ADDR_WIDTH-1:0] bram_addr = prog_active ? prog_waddr[ADDR_WIDTH-1:0]
                                                : word_index[ADDR_WIDTH-1:0];

  assign rdata = error ? 32'b0 : rom_q;

  // Synchronous reset eliminates Vivado REQP-1839 async-control DRC warnings on RAMB36E1
  always_ff @(posedge clk) begin
    if (!rst_n || prog_active) begin
      ready <= 1'b0;
      error <= 1'b0;
    end else begin
      ready <= req;
      error <= req && addr_bad;
    end
  end

  always_ff @(posedge clk) begin
    if (prog_active && prog_we) begin
      mem[bram_addr] <= prog_wdata;
    end
    rom_q <= mem[bram_addr];
  end
endmodule
