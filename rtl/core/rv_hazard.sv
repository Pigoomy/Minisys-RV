`timescale 1ns/1ps
module rv_hazard(input logic x_valid,x_load,
  input logic [4:0] x_rd,d_rs1,d_rs2, input logic d_use1,d_use2,
  output logic load_use);
  assign load_use=x_valid && x_load && x_rd!=0 &&
    ((d_use1 && d_rs1==x_rd) || (d_use2 && d_rs2==x_rd));
endmodule
