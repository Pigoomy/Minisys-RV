`timescale 1ns/1ps
// RV32 integer C expansion. Floating point and RV64-only encodings trap.
// HINT encodings execute as harmless writes to x0 or identity operations.
module rv_decompress(input logic [15:0] ci,
  output logic [31:0] inst, output logic illegal);
  logic [4:0] rd,rp1,rp2;
  logic [31:0] imm;
  function automatic [31:0] it(input [6:0] op,input [4:0] d,
    input [2:0] f,input [4:0] s,input [31:0] v);
    it={v[11:0],s,f,d,op};
  endfunction
  function automatic [31:0] rt(input [6:0] f7,input [4:0] d,
    input [2:0] f,input [4:0] a,b);
    rt={f7,b,a,f,d,7'h33};
  endfunction
  function automatic [31:0] st(input [4:0] a,b,input [31:0] v);
    st={v[11:5],b,a,3'b010,v[4:0],7'h23};
  endfunction
  function automatic [31:0] bt(input [4:0] a,input logic ne,input [31:0] v);
    bt={v[12],v[10:5],5'd0,a,2'b00,ne,v[4:1],v[11],7'h63};
  endfunction
  function automatic [31:0] jt(input [4:0] d,input [31:0] v);
    jt={v[20],v[10:1],v[11],v[19:12],d,7'h6f};
  endfunction
  always_comb begin
    rd=ci[11:7]; rp1={2'b01,ci[9:7]}; rp2={2'b01,ci[4:2]};
    inst=32'h00000013; illegal=0; imm=0;
    case(ci[1:0])
      0:case(ci[15:13])
        0:begin // ADDI4SPN: nzuimm[9:2]
          imm={22'b0,ci[10:7],ci[12:11],ci[5],ci[6],2'b0};
          inst=it(7'h13,rp2,0,2,imm); illegal=(imm==0);
        end
        2:begin
          imm={25'b0,ci[5],ci[12:10],ci[6],2'b0};
          inst=it(7'h03,rp2,2,rp1,imm);
        end
        6:begin
          imm={25'b0,ci[5],ci[12:10],ci[6],2'b0}; inst=st(rp1,rp2,imm);
        end
        default:illegal=1;
      endcase
      1:case(ci[15:13])
        0:begin imm={{26{ci[12]}},ci[12],ci[6:2]}; inst=it(7'h13,rd,0,rd,imm); end
        1,5:begin
          imm={{20{ci[12]}},ci[12],ci[8],ci[10:9],ci[6],ci[7],ci[2],ci[11],ci[5:3],1'b0};
          inst=jt(ci[15:13]==1 ? 5'd1 : 5'd0,imm);
        end
        2:begin imm={{26{ci[12]}},ci[12],ci[6:2]}; inst=it(7'h13,rd,0,0,imm); end
        3:begin
          if(rd==2) begin
            imm={{22{ci[12]}},ci[12],ci[4:3],ci[5],ci[2],ci[6],4'b0};
            inst=it(7'h13,2,0,2,imm);
          end else begin
            imm={{14{ci[12]}},ci[12],ci[6:2],12'b0}; inst={imm[31:12],rd,7'h37};
          end
          illegal=(imm==0);
        end
        4:case(ci[11:10])
          0,1:begin
            imm={27'b0,ci[6:2]}; if(ci[10]) imm=imm|32'h400;
            inst=it(7'h13,rp1,5,rp1,imm); illegal=ci[12];
          end
          2:begin imm={{26{ci[12]}},ci[12],ci[6:2]}; inst=it(7'h13,rp1,7,rp1,imm); end
          3:begin
            illegal=ci[12];
            case(ci[6:5])
              0:inst=rt(7'h20,rp1,0,rp1,rp2);
              1:inst=rt(0,rp1,4,rp1,rp2);
              2:inst=rt(0,rp1,6,rp1,rp2);
              3:inst=rt(0,rp1,7,rp1,rp2);
            endcase
          end
        endcase
        6,7:begin
          imm={{23{ci[12]}},ci[12],ci[6:5],ci[2],ci[11:10],ci[4:3],1'b0};
          inst=bt(rp1,ci[13],imm);
        end
        default:illegal=1;
      endcase
      2:case(ci[15:13])
        0:begin imm={27'b0,ci[6:2]}; inst=it(7'h13,rd,1,rd,imm); illegal=ci[12]; end
        2:begin
          imm={24'b0,ci[3:2],ci[12],ci[6:4],2'b0};
          inst=it(7'h03,rd,2,2,imm); illegal=(rd==0);
        end
        4:begin
          if(!ci[12]) begin
            if(ci[6:2]==0) begin inst=it(7'h67,0,0,rd,0); illegal=(rd==0); end
            else inst=rt(0,rd,0,0,ci[6:2]);
          end else begin
            if(ci[6:2]==0) begin
              if(rd==0) inst=32'h00100073;
              else inst=it(7'h67,1,0,rd,0);
            end else inst=rt(0,rd,0,rd,ci[6:2]);
          end
        end
        6:begin
          imm={24'b0,ci[8:7],ci[12:9],2'b0}; inst=st(2,ci[6:2],imm);
        end
        default:illegal=1;
      endcase
      default:illegal=1;
    endcase
  end
endmodule
