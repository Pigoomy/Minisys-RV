`timescale 1ns/1ps
// Core completion interface -> APB4 master. No timeout is imposed.
// The SoC must provide a default slave/error response for unmapped addresses.
module rv_apb_bridge(input logic clk,rst_n,req,write,
  input logic [31:0] addr,wdata,input logic [3:0] wstrb,
  output logic ready,error,output logic [31:0] rdata,
  output logic psel,penable,pwrite,output logic [31:0] paddr,pwdata,
  output logic [3:0] pstrb,input logic pready,pslverr,input logic [31:0] prdata);
  localparam IDLE=0,SETUP=1,ACCESS=2;
  logic [1:0] state;
  assign psel=(state!=IDLE); assign penable=(state==ACCESS);
  assign ready=(state==ACCESS) && pready;
  assign error=ready && pslverr; assign rdata=prdata;
  always_ff @(posedge clk)
    if(!rst_n) begin state<=IDLE; pwrite<=0; paddr<=0; pwdata<=0; pstrb<=0; end
    else case(state)
      IDLE:if(req) begin
        paddr<=addr; pwdata<=wdata; pstrb<=write?wstrb:4'b0; pwrite<=write; state<=SETUP;
      end
      SETUP:state<=ACCESS;
      ACCESS:if(pready) state<=IDLE;
      default:state<=IDLE;
    endcase
endmodule
