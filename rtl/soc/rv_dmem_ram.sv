`timescale 1ns/1ps
// 64 KiB (16384 x 32-bit) Harvard Data Memory (DMEM) at BASE = 0x0000_0000
// Infers Single-Port Byte-Write-Enable Xilinx Block RAM (16 x RAMB36E1 on Artix-7).
// Optimized access timing:
//   - Stores (sb/sh/sw) : 1 clock cycle (0 stall cycles in MEM)
//   - Loads  (lb/lh/lw) : 2 clock cycles (1-cycle synchronous BRAM read)
module rv_dmem_ram #(
  parameter int WORDS = 16384,
  parameter logic [31:0] BASE = 32'h0000_0000,
  parameter string INIT_FILE = ""
)(
  input  logic        clk,
  input  logic        rst_n,
  // CPU data port (completion handshake)
  input  logic        req,
  input  logic        write,
  input  logic [31:0] addr,
  input  logic [31:0] wdata,
  input  logic [3:0]  wstrb,
  output logic        ready,
  output logic        error,
  output logic [31:0] rdata,
  // UART Program Loader write port
  input  logic        prog_active,
  input  logic        prog_we,
  input  logic [13:0] prog_waddr,
  input  logic [31:0] prog_wdata
);
  localparam int ADDR_WIDTH = (WORDS > 1) ? $clog2(WORDS) : 1;

  (* ram_style = "block" *) logic [31:0] mem [0:WORDS-1];

  logic        read_busy;
  logic        read_error;
  logic [31:0] ram_q;

  initial begin
    if (INIT_FILE != "") begin
      $readmemh(INIT_FILE, mem);
    end
  end

  wire [31:0] word_index = (addr - BASE) >> 2;
  wire        addr_bad   = (addr < BASE) || (word_index >= WORDS);

  // Stores complete immediately on their first cycle; loads complete on the cycle after BRAM latch
  assign ready = !prog_active && (write ? req : read_busy);
  assign error = !prog_active && (write ? (req && addr_bad) : read_error);
  assign rdata = error ? 32'b0 : ram_q;

  // Synchronous reset eliminates Vivado REQP-1839 async-control DRC warnings on RAMB36E1
  always_ff @(posedge clk) begin
    if (!rst_n || prog_active) begin
      read_busy  <= 1'b0;
      read_error <= 1'b0;
    end else if (read_busy) begin
      read_busy  <= 1'b0;
      read_error <= 1'b0;
    end else if (req && !write) begin
      read_busy  <= 1'b1;
      read_error <= addr_bad;
    end
  end

  wire cpu_we = rst_n && !prog_active && req && write && !addr_bad;
  wire [ADDR_WIDTH-1:0] bram_addr = prog_active ? prog_waddr[ADDR_WIDTH-1:0]
                                                : word_index[ADDR_WIDTH-1:0];
  wire [3:0]  bram_we  = prog_active ? (prog_we ? 4'b1111 : 4'b0000)
                                     : (cpu_we  ? wstrb   : 4'b0000);
  wire [31:0] bram_din = prog_active ? prog_wdata : wdata;

  // Single-port byte-enabled synchronous BRAM process (Xilinx UG901 template)
  always_ff @(posedge clk) begin
    for (int i = 0; i < 4; i++) begin
      if (bram_we[i]) mem[bram_addr][i*8 +: 8] <= bram_din[i*8 +: 8];
    end
    ram_q <= mem[bram_addr];
  end
endmodule
