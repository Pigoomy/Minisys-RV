`timescale 1ns/1ps
// Combinational RV32I Conditional Branch Comparator
module rv_branch (
  input  logic [31:0] rs1_data,
  input  logic [31:0] rs2_data,
  input  logic [2:0]  branch_type,
  output logic        branch_taken
);
  localparam logic [2:0]
    BR_NONE = 3'b000,
    BR_BEQ  = 3'b001,
    BR_BNE  = 3'b010,
    BR_BLT  = 3'b011,
    BR_BGE  = 3'b100,
    BR_BLTU = 3'b101,
    BR_BGEU = 3'b110;

  always_comb begin
    case (branch_type)
      BR_BEQ:  branch_taken = (rs1_data == rs2_data);
      BR_BNE:  branch_taken = (rs1_data != rs2_data);
      BR_BLT:  branch_taken = ($signed(rs1_data) <  $signed(rs2_data));
      BR_BGE:  branch_taken = ($signed(rs1_data) >= $signed(rs2_data));
      BR_BLTU: branch_taken = (rs1_data <  rs2_data);
      BR_BGEU: branch_taken = (rs1_data >= rs2_data);
      default: branch_taken = 1'b0;
    endcase
  end
endmodule
