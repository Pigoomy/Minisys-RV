`timescale 1ns/1ps
// Combinational RV32I ALU — imports canonical ALU_* opcodes directly from rv_pkg.
module rv_alu (
  input  logic [31:0] alu_a,
  input  logic [31:0] alu_b,
  input  logic [3:0]  alu_op,
  output logic [31:0] alu_result
);
  import rv_pkg::*;

  always_comb begin
    case (alu_op)
      ALU_ADD:  alu_result = alu_a + alu_b;
      ALU_SUB:  alu_result = alu_a - alu_b;
      ALU_AND:  alu_result = alu_a & alu_b;
      ALU_OR:   alu_result = alu_a | alu_b;
      ALU_XOR:  alu_result = alu_a ^ alu_b;
      ALU_SLL:  alu_result = alu_a << alu_b[4:0];
      ALU_SRL:  alu_result = alu_a >> alu_b[4:0];
      ALU_SRA:  alu_result = $signed(alu_a) >>> alu_b[4:0];
      ALU_SLT:  alu_result = ($signed(alu_a) < $signed(alu_b)) ? 32'd1 : 32'd0;
      ALU_SLTU: alu_result = (alu_a < alu_b) ? 32'd1 : 32'd0;
      default:  alu_result = 32'd0;
    endcase
  end
endmodule
