`timescale 1ns/1ps
module rv_decoder(input logic [31:0] inst,
  output rv_pkg::control_t c, output logic [31:0] imm);
  import rv_pkg::*;
  logic legal;
  logic [6:0] op,f7;
  logic [2:0] f3;
  assign op=inst[6:0]; assign f3=inst[14:12]; assign f7=inst[31:25];
  always_comb begin
    c='0; c.alu_op=ALU_ADD; c.size=2; imm=0; legal=0;
    case(op)
      7'h33: begin
        c.reg_write=1; c.use_rs1=1; c.use_rs2=1;
        if(f7==1) begin c.muldiv=1; c.m_op=f3; legal=1; end
        else case({f7,f3})
          10'h000: begin c.alu_op=ALU_ADD; legal=1; end
          10'h100: begin c.alu_op=ALU_SUB; legal=1; end
          10'h001: begin c.alu_op=ALU_SLL; legal=1; end
          10'h002: begin c.alu_op=ALU_SLT; legal=1; end
          10'h003: begin c.alu_op=ALU_SLTU; legal=1; end
          10'h004: begin c.alu_op=ALU_XOR; legal=1; end
          10'h005: begin c.alu_op=ALU_SRL; legal=1; end
          10'h105: begin c.alu_op=ALU_SRA; legal=1; end
          10'h006: begin c.alu_op=ALU_OR; legal=1; end
          10'h007: begin c.alu_op=ALU_AND; legal=1; end
          default: ;
        endcase
      end
      7'h13: begin
        c.reg_write=1; c.use_rs1=1; c.alu_imm=1;
        imm={{20{inst[31]}},inst[31:20]}; legal=1;
        case(f3)
          0:c.alu_op=ALU_ADD; 2:c.alu_op=ALU_SLT; 3:c.alu_op=ALU_SLTU;
          4:c.alu_op=ALU_XOR; 6:c.alu_op=ALU_OR; 7:c.alu_op=ALU_AND;
          1:begin c.alu_op=ALU_SLL; legal=(f7==0); end
          5:begin c.alu_op=inst[30]?ALU_SRA:ALU_SRL; legal=(f7==0 || f7==7'h20); end
          default:legal=0;
        endcase
      end
      7'h03: begin
        c.load=1; c.reg_write=1; c.use_rs1=1; c.alu_imm=1;
        c.size=f3[1:0]; c.unsigned_load=f3[2];
        imm={{20{inst[31]}},inst[31:20]};
        legal=(f3==0 || f3==1 || f3==2 || f3==4 || f3==5);
      end
      7'h23: begin
        c.store=1; c.use_rs1=1; c.use_rs2=1; c.alu_imm=1; c.size=f3[1:0];
        imm={{20{inst[31]}},inst[31:25],inst[11:7]}; legal=(f3<=2);
      end
      7'h63: begin
        c.use_rs1=1; c.use_rs2=1;
        imm={{19{inst[31]}},inst[31],inst[7],inst[30:25],inst[11:8],1'b0};
        case(f3)
          0:begin c.branch=1; legal=1; end
          1:begin c.branch=2; legal=1; end
          4:begin c.branch=3; legal=1; end
          5:begin c.branch=4; legal=1; end
          6:begin c.branch=5; legal=1; end
          7:begin c.branch=6; legal=1; end
          default:;
        endcase
      end
      7'h6f: begin
        c.jump=1; c.reg_write=1; legal=1;
        imm={{11{inst[31]}},inst[31],inst[19:12],inst[20],inst[30:21],1'b0};
      end
      7'h67: begin
        c.jump=2; c.reg_write=1; c.use_rs1=1; legal=(f3==0);
        imm={{20{inst[31]}},inst[31:20]};
      end
      7'h37,7'h17: begin
        c.reg_write=1; c.alu_imm=1; c.a_sel=(op==7'h17)?2'd1:2'd2;
        imm={inst[31:12],12'b0}; legal=1;
      end
      7'h0f: begin
        // No cache or outstanding data transactions after MEM: FENCE is a NOP.
        if(f3==0) legal=1;
        if(f3==1) begin legal=1; c.sys=SYS_FENCEI; end
      end
      7'h73: begin
        if(f3==0) case(inst)
          32'h00000073:begin legal=1; c.sys=SYS_ECALL; end
          32'h00100073:begin legal=1; c.sys=SYS_EBREAK; end
          32'h30200073:begin legal=1; c.sys=SYS_MRET; end
          32'h10500073:begin legal=1; c.sys=SYS_WFI; end // legal NOP hint
          default:;
        endcase
        else if(f3!=4) begin
          legal=1; c.csr=1; c.csr_op=f3; c.reg_write=1; c.use_rs1=!f3[2];
        end
      end
      default:;
    endcase
    c.illegal=!legal;
    if(!legal) begin c.reg_write=0; c.load=0; c.store=0; end
  end
endmodule
