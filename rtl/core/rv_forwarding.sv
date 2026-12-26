`timescale 1ns/1ps
module rv_forwarding(input logic [4:0] rs1,rs2,m_rd,w_rd,
  input logic m_we,w_we, input logic [31:0] v1,v2,m_data,w_data,
  output logic [31:0] a,b);
  always_comb begin
    a=v1; b=v2;
    if(w_we && w_rd!=0 && w_rd==rs1) a=w_data;
    if(w_we && w_rd!=0 && w_rd==rs2) b=w_data;
    // The nearest older producer has priority.
    if(m_we && m_rd!=0 && m_rd==rs1) a=m_data;
    if(m_we && m_rd!=0 && m_rd==rs2) b=m_data;
    if(rs1==0) a=0;
    if(rs2==0) b=0;
  end
endmodule
