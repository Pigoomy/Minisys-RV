`timescale 1ns/1ps
// Shared stage payloads. The original instruction is kept for tracing/mtval;
// the expanded instruction is used only by the 32-bit decoder.
package rv_pkg;
  localparam logic [3:0] ALU_ADD=0, ALU_SUB=1, ALU_AND=2, ALU_OR=3,
    ALU_XOR=4, ALU_SLL=5, ALU_SRL=6, ALU_SRA=7, ALU_SLT=8, ALU_SLTU=9;
  localparam logic [2:0] SYS_NONE=0, SYS_ECALL=1, SYS_EBREAK=2,
    SYS_MRET=3, SYS_WFI=4, SYS_FENCEI=5;
  typedef struct packed {
    logic reg_write, use_rs1, use_rs2, alu_imm;
    logic [1:0] a_sel; // 0=rs1, 1=instruction PC, 2=zero
    logic [3:0] alu_op;
    logic [2:0] branch;
    logic [1:0] jump; // 1=JAL, 2=JALR
    logic load, store;
    logic [1:0] size;
    logic unsigned_load, muldiv;
    logic [2:0] m_op;
    logic csr;
    logic [2:0] csr_op, sys;
    logic illegal;
  } control_t;
  typedef struct packed {
    logic [31:0] pc, raw;
    logic [2:0] len;
    logic fault;
    logic [31:0] cause, tval;
  } fetch_t;
  typedef struct packed {
    fetch_t f;
    logic [31:0] inst, imm, v1, v2;
    logic [4:0] rs1, rs2, rd;
    logic pred_taken;
    control_t c;
  } execute_t;
  typedef struct packed {
    fetch_t f;
    logic [31:0] next_pc, result, address, store_data;
    logic [4:0] rd;
    logic reg_write, load, store;
    logic [1:0] size;
    logic unsigned_load;
    logic csr_write;
    logic [11:0] csr_addr;
    logic [31:0] csr_data;
    logic mret;
  } memory_t;
  typedef struct packed {
    memory_t m;
    logic [3:0] rmask, wmask;
    logic [31:0] bus_rdata, bus_wdata;
  } writeback_t;
endpackage
