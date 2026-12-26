`timescale 1ns/1ps
// Two asynchronous read ports, rising-edge write, explicit WB -> ID bypass.
module rv_regfile(input logic clk,rst_n,we,
  input logic [4:0] wa,ra1,ra2, input logic [31:0] wd,
  output logic [31:0] rd1,rd2);
  logic [31:0] regs[0:31];
  assign regs[0]=32'b0;
  genvar g;
  generate for(g=1;g<32;g=g+1) begin: entries
    always_ff @(posedge clk)
      if(!rst_n) regs[g]<=0;
      else if(we && wa==g) regs[g]<=wd;
  end endgenerate
  always_comb begin
    rd1=ra1==0 ? 0 : ((we && wa==ra1) ? wd : regs[ra1]);
    rd2=ra2==0 ? 0 : ((we && wa==ra2) ? wd : regs[ra2]);
  end
endmodule
