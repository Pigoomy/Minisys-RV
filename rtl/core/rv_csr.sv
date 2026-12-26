`timescale 1ns/1ps
// Deliberately small M-only CSR bank; see docs/Minisys-RV_SoC硬件与外设规范_v1.0.md for the contract.
module rv_csr #(parameter ENABLE_C=1, parameter [31:0] RESET_MTVEC=32'h100)(
  input logic clk,rst_n, input logic [11:0] read_addr,
  input logic read_write_intent,output logic [31:0] read_data,output logic illegal,
  input logic write_en,input logic [11:0] write_addr,input logic [31:0] write_data,
  input logic retire,trap,mret,input logic [31:0] trap_pc,trap_cause,trap_value,
  input logic irq_external,irq_timer,irq_software,
  output logic irq_pending,output logic [31:0] irq_cause,mtvec,mepc);
  logic mie_global,mpie;
  logic [31:0] mie,mcause,mtval,mscratch,mip;
  logic [63:0] mcycle,minstret;
  logic known,readonly;
  assign mip={20'b0,irq_external,3'b0,irq_timer,3'b0,irq_software,3'b0};
  always_comb begin
    irq_pending=0; irq_cause=0;
    if(mie_global) begin
      if(mie[11] && irq_external) begin irq_pending=1; irq_cause=32'h8000000b; end
      else if(mie[3] && irq_software) begin irq_pending=1; irq_cause=32'h80000003; end
      else if(mie[7] && irq_timer) begin irq_pending=1; irq_cause=32'h80000007; end
    end
    known=1; readonly=0; read_data=0;
    case(read_addr)
      12'h300:read_data=32'h1800 | (mie_global?32'h8:0) | (mpie?32'h80:0);
      12'h301:read_data=32'h40001100 | (ENABLE_C?32'h4:0);
      12'h304:read_data=mie;
      12'h305:read_data=mtvec;
      12'h340:read_data=mscratch;
      12'h341:read_data=mepc;
      12'h342:read_data=mcause;
      12'h343:read_data=mtval;
      12'h344:read_data=mip;
      12'hb00,12'hc00:read_data=mcycle[31:0];
      12'hb80,12'hc80:read_data=mcycle[63:32];
      12'hb02,12'hc02:read_data=minstret[31:0];
      12'hb82,12'hc82:read_data=minstret[63:32];
      12'hf11,12'hf12,12'hf13,12'hf14:read_data=0;
      default:known=0;
    endcase
    readonly=(read_addr[11:10]==3);
    illegal=!known || (readonly && read_write_intent);
  end
  always_ff @(posedge clk) begin
    if(!rst_n) begin
      mie_global<=0; mpie<=0; mie<=0; mtvec<=RESET_MTVEC & 32'hfffffffc;
      mepc<=0; mcause<=0; mtval<=0; mscratch<=0; mcycle<=0; minstret<=0;
    end else begin
      mcycle<=mcycle+1;
      if(retire) minstret<=minstret+1;
      if(write_en) case(write_addr)
        12'h300:begin mie_global<=write_data[3]; mpie<=write_data[7]; end
        12'h304:mie<=write_data & 32'h888;
        12'h305:mtvec<={write_data[31:2],1'b0,(write_data[1:0]==1)};
        12'h340:mscratch<=write_data;
        12'h341:mepc<=write_data & (ENABLE_C?32'hfffffffe:32'hfffffffc);
        12'h342:mcause<=write_data;
        12'h343:mtval<=write_data;
        // Assign the WHOLE counter: a half-write also suppresses the automatic
        // increment of the untouched half, including carry at low-word wrap.
        12'hb00:mcycle<={mcycle[63:32],write_data};
        12'hb80:mcycle<={write_data,mcycle[31:0]};
        12'hb02:minstret<={minstret[63:32],write_data};
        12'hb82:minstret<={write_data,minstret[31:0]};
        default:; // constant misa and hardware-owned mip ignore writes
      endcase
      if(mret) begin mie_global<=mpie; mpie<=1; end
      if(trap) begin
        mepc<=trap_pc & (ENABLE_C?32'hfffffffe:32'hfffffffc);
        mcause<=trap_cause; mtval<=trap_value; mpie<=mie_global; mie_global<=0;
      end
    end
  end
endmodule
