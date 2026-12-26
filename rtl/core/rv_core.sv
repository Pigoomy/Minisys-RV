`timescale 1ns/1ps
module rv_core #(parameter ENABLE_C=1, parameter [31:0] RESET_PC=0,
  parameter [31:0] RESET_MTVEC=32'h100)(
  input logic clk,rst_n,
  output logic i_req,output logic [31:0] i_addr,
  input logic i_ready,i_error,input logic [31:0] i_rdata,
  output logic d_req,d_write,output logic [31:0] d_addr,d_wdata,
  output logic [3:0] d_wstrb,output logic [1:0] d_size,
  input logic d_ready,d_error,input logic [31:0] d_rdata,
  input logic irq_external,irq_timer,irq_software,
  output logic retire_valid,output logic [31:0] retire_pc,retire_insn,retire_next_pc,
  output logic retire_rd_we,output logic [4:0] retire_rd,
  output logic [31:0] retire_rd_data,retire_mem_addr,
  output logic [3:0] retire_mem_rmask,retire_mem_wmask,
  output logic [31:0] retire_mem_rdata,retire_mem_wdata,
  output logic trap_valid,output logic [31:0] trap_pc,trap_cause,trap_tval,
  output logic debug_load_use,debug_mem_wait,debug_muldiv_wait,debug_redirect
);
  import rv_pkg::*;
  fetch_t f,d;
  execute_t x,x_in;
  memory_t m,m_in;
  writeback_t w,w_in;
  control_t dc;
  logic fv,dv,xv,mv,wv,f_consume,d_allow,d_can_fire,d_fire,x_allow,x_fire,m_allow,m_done;
  logic [31:0] d_inst,d_expanded,d_imm,d_target,rf1,rf2,forward1,forward2;
  logic compressed_illegal,d_illegal,d_target_misaligned,d_pred_taken,id_redirect;
  logic load_use,serial_d,serial_busy;
  logic [31:0] alu_a,alu_b,alu_result,target,seq_pc;
  logic branch_taken,actual_taken,ex_redirect;
  logic md_busy,md_done,md_started,md_start,x_done;
  logic [31:0] md_result;
  logic [31:0] csr_read,csr_operand,csr_new,mtvec,mepc,irq_cause;
  logic csr_illegal,csr_intent,irq_pending,irq_take,m_trap,m_return;
  logic redirect,kill_all;
  logic [31:0] redirect_pc,arch_next_pc,load_shifted,load_value,m_value;
  logic [3:0] lanes;
  logic m_access,m_error,m_forward,ex_uses_m_load;

  rv_fetch #(.ENABLE_C(ENABLE_C),.RESET_PC(RESET_PC)) fetch(
    .clk(clk),.rst_n(rst_n),.redirect(redirect),.redirect_pc(redirect_pc),
    .id_redirect(id_redirect),.id_redirect_pc(d_target),
    .req(i_req),.addr(i_addr),.ready(i_ready),.error(i_error),.rdata(i_rdata),
    .valid(fv),.consume(f_consume),.data(f));
  rv_decompress decompress(.ci(d.raw[15:0]),.inst(d_expanded),.illegal(compressed_illegal));
  assign d_inst=(d.len==2)?d_expanded:d.raw;
  rv_decoder decoder(.inst(d_inst),.c(dc),.imm(d_imm));
  rv_regfile regfile(.clk(clk),.rst_n(rst_n),.we(retire_rd_we),
    .wa(w.m.rd),.wd(w.m.result),.ra1(d_inst[19:15]),.ra2(d_inst[24:20]),.rd1(rf1),.rd2(rf2));
  rv_hazard hazard(.x_valid(xv),.x_load(x.c.load),.x_rd(x.rd),
    .d_rs1(d_inst[19:15]),.d_rs2(d_inst[24:20]),.d_use1(dc.use_rs1),
    .d_use2(dc.use_rs2),.load_use(load_use));
  assign serial_d=dc.csr || dc.sys!=SYS_NONE;
  // Serialize CSR/system operations, including both older and younger instructions.
  assign serial_busy=(xv && (x.c.csr || x.c.sys!=SYS_NONE)) ||
    (mv && (m.csr_write || m.mret)) || (wv && (w.m.csr_write || w.m.mret));
  assign d_can_fire=dv && x_allow && !load_use && !irq_pending && !serial_busy &&
    (!serial_d || (!xv && !mv && !wv));
  assign d_fire=d_can_fire && !redirect;
  assign d_allow=!dv || d_fire;

  // ID-stage early unconditional jump (JAL/C.J/C.JAL) + static BTFN branch prediction (imm < 0).
  // Kept independent of `redirect` so EX branch resolution never enters the IMEM BRAM address cone.
  assign d_target=d.pc+d_imm;
  assign d_target_misaligned=ENABLE_C ? d_target[0] : (|d_target[1:0]);
  assign d_illegal=dc.illegal || (d.len==3'd2 && (!ENABLE_C || compressed_illegal));
  assign d_pred_taken=!d.fault && !d_illegal && !d_target_misaligned &&
    ((dc.jump==2'd1) || ((dc.branch!=3'd0) && d_imm[31]));
  assign id_redirect=d_can_fire && d_pred_taken;
  assign f_consume=d_allow && !redirect && !id_redirect;
  always_comb begin
    x_in='0; x_in.f=d; x_in.inst=d_inst; x_in.imm=d_imm; x_in.c=dc;
    x_in.v1=rf1; x_in.v2=rf2; x_in.rs1=d_inst[19:15];
    x_in.rs2=d_inst[24:20]; x_in.rd=d_inst[11:7];
    x_in.pred_taken=d_pred_taken;
    if(d.len==2 && (!ENABLE_C || compressed_illegal)) x_in.c.illegal=1;
  end
  rv_if_id if_id(.clk(clk),.rst_n(rst_n),.kill(redirect || id_redirect),.advance(d_allow),
    .in_valid(fv),.in_data(f),.out_valid(dv),.out_data(d));
  rv_id_ex id_ex(.clk(clk),.rst_n(rst_n),.kill(redirect),.advance(x_allow),
    .in_valid(d_fire),.in_data(x_in),.forwarded1(forward1),.forwarded2(forward2),
    .out_valid(xv),.out_data(x));
  rv_forwarding forwarding(.rs1(x.rs1),.rs2(x.rs2),.m_rd(m.rd),.w_rd(w.m.rd),
    .m_we(m_forward),.w_we(retire_rd_we),.v1(x.v1),.v2(x.v2),
    .m_data(m.result),.w_data(w.m.result),.a(forward1),.b(forward2));
  assign alu_a=x.c.a_sel==1 ? x.f.pc : (x.c.a_sel==2 ? 32'b0:forward1);
  assign alu_b=x.c.alu_imm ? x.imm:forward2;
  rv_alu alu(.alu_a(alu_a),.alu_b(alu_b),.alu_op(x.c.alu_op),.alu_result(alu_result));
  rv_branch branch(.rs1_data(forward1),.rs2_data(forward2),
    .branch_type(x.c.branch),.branch_taken(branch_taken));
  assign seq_pc=x.f.pc+{29'b0,x.f.len};
  assign target=(x.c.jump==2)?((forward1+x.imm)&32'hfffffffe):(x.f.pc+x.imm);
  assign csr_operand=x.c.csr_op[2]?{27'b0,x.rs1}:forward1;
  assign csr_intent=(x.c.csr_op[1:0]==1) || x.rs1!=0;
  always_comb begin
    case(x.c.csr_op[1:0])
      1:csr_new=csr_operand;
      2:csr_new=csr_read | csr_operand;
      3:csr_new=csr_read & ~csr_operand;
      default:csr_new=csr_read;
    endcase
    m_in='0; m_in.f=x.f; m_in.next_pc=seq_pc; m_in.result=alu_result;
    m_in.address=alu_result; m_in.store_data=forward2;
    m_in.rd=x.rd; m_in.reg_write=x.c.reg_write;
    m_in.load=x.c.load; m_in.store=x.c.store; m_in.size=x.c.size;
    m_in.unsigned_load=x.c.unsigned_load;
    m_in.csr_write=x.c.csr && csr_intent;
    m_in.csr_addr=x.inst[31:20]; m_in.csr_data=csr_new;
    m_in.mret=(x.c.sys==SYS_MRET);
    if(x.c.muldiv) m_in.result=md_result;
    if(x.c.csr) m_in.result=csr_read;
    if(x.c.jump!=0) m_in.result=seq_pc;
    if(branch_taken || x.c.jump!=0) m_in.next_pc=target;
    if(!x.f.fault) begin
      if(x.c.illegal || (x.c.csr && csr_illegal)) begin
        m_in.f.fault=1; m_in.f.cause=2; m_in.f.tval=x.f.raw;
      end else if(x.c.sys==SYS_ECALL || x.c.sys==SYS_EBREAK) begin
        m_in.f.fault=1; m_in.f.cause=x.c.sys==SYS_ECALL?32'd11:32'd3;
        m_in.f.tval=x.c.sys==SYS_ECALL?32'b0:x.f.pc;
      end else if((x.c.load || x.c.store) &&
        ((x.c.size==1 && alu_result[0]) || (x.c.size==2 && |alu_result[1:0]))) begin
        m_in.f.fault=1; m_in.f.cause=x.c.store?32'd6:32'd4; m_in.f.tval=alu_result;
      end else if((branch_taken || x.c.jump!=0) &&
        (ENABLE_C?target[0]:(|target[1:0]))) begin
        m_in.f.fault=1; m_in.f.cause=0; m_in.f.tval=target;
      end
    end
  end
  // Cut combinational MEM-load BRAM->EX path: stall EX by 1 cycle only if EX
  // directly consumes an in-flight MEM load, then forward cleanly from WB FF.
  assign ex_uses_m_load=xv && mv && m.load && m.reg_write && (m.rd!=5'd0) && !m.f.fault &&
    ((x.c.use_rs1 && (x.rs1==m.rd)) || (x.c.use_rs2 && (x.rs2==m.rd)));
  assign md_start=xv && x.c.muldiv && !x.f.fault && !x.c.illegal && !ex_uses_m_load && !md_started && m_allow;
  rv_muldiv muldiv(.clk(clk),.rst_n(rst_n),.kill(kill_all),.start(md_start),
    .op(x.c.m_op),.a(forward1),.b(forward2),.busy(md_busy),.done(md_done),.result(md_result));
  always_ff @(posedge clk)
    if(!rst_n) md_started<=0;
    else if(redirect || x_allow) md_started<=0;
    else if(md_start) md_started<=1;
  assign x_done=!ex_uses_m_load && (!x.c.muldiv || x.f.fault || x.c.illegal || (md_started && md_done));
  assign x_allow=!xv || (x_done && m_allow);
  assign x_fire=xv && x_done && m_allow && !kill_all;
  assign actual_taken=branch_taken || (x.c.jump!=2'd0);
  assign ex_redirect=x_fire && !m_in.f.fault &&
    ((actual_taken!=x.pred_taken) || x.c.sys==SYS_FENCEI);

  assign m_access=m.load || m.store;
  assign d_req=rst_n && mv && m_access && !m.f.fault;
  assign d_write=m.store;
  assign d_addr=m.address;
  assign d_size=m.size;
  assign lanes=(m.size==0 ? 4'b0001:(m.size==1?4'b0011:4'b1111)) << m.address[1:0];
  assign d_wstrb=d_req && d_write ? lanes:4'b0;
  assign d_wdata=m.store_data << (8*m.address[1:0]);
  assign m_done=m.f.fault || !m_access || d_ready;
  assign m_allow=!mv || m_done;
  assign m_error=m_access && d_ready && d_error;
  assign m_trap=mv && m_done && (m.f.fault || m_error);
  assign m_return=mv && m_done && m.mret && !m_trap;
  assign load_shifted=d_rdata >> (8*m.address[1:0]);
  always_comb begin
    case(m.size)
      0:load_value=m.unsigned_load?{24'b0,load_shifted[7:0]}:{{24{load_shifted[7]}},load_shifted[7:0]};
      1:load_value=m.unsigned_load?{16'b0,load_shifted[15:0]}:{{16{load_shifted[15]}},load_shifted[15:0]};
      default:load_value=d_rdata;
    endcase
    m_value=m.load?load_value:m.result;
    w_in='0; w_in.m=m; w_in.m.result=m_value;
    if(m.mret) w_in.m.next_pc=mepc;
    w_in.rmask=m.load?lanes:4'b0; w_in.wmask=m.store?lanes:4'b0;
    w_in.bus_rdata=d_rdata; w_in.bus_wdata=d_wdata;
  end
  assign m_forward=mv && !m.load && m.reg_write && !m.f.fault;
  rv_ex_mem ex_mem(.clk(clk),.rst_n(rst_n),.kill(kill_all),.advance(m_allow),
    .in_valid(x_fire),.in_data(m_in),.out_valid(mv),.out_data(m));
  rv_mem_wb mem_wb(.clk(clk),.rst_n(rst_n),.kill(1'b0),.advance(1'b1),
    .in_valid(mv && m_done && !m_trap),.in_data(w_in),.out_valid(wv),.out_data(w));

  // Interrupts stop ID, drain older EX/MEM/WB, then enter at a clean boundary.
  assign irq_take=irq_pending && !xv && !mv && !wv;
  assign trap_valid=rst_n && (m_trap || irq_take);
  assign trap_pc=irq_take?arch_next_pc:m.f.pc;
  assign trap_cause=irq_take?irq_cause:(m.f.fault?m.f.cause:(m.store?32'd7:32'd5));
  assign trap_tval=irq_take?32'b0:(m.f.fault?m.f.tval:m.address);
  assign kill_all=m_trap || irq_take || m_return;
  assign redirect=kill_all || ex_redirect;
  always_comb begin
    redirect_pc=m_in.next_pc;
    if(m_return) redirect_pc=mepc;
    if(m_trap || irq_take) begin
      redirect_pc=mtvec & 32'hfffffffc;
      if(irq_take && mtvec[1:0]==1) redirect_pc=(mtvec & 32'hfffffffc)+((irq_cause & 32'h7fffffff)<<2);
    end
  end
  always_ff @(posedge clk)
    if(!rst_n) arch_next_pc<=RESET_PC;
    else if(retire_valid) arch_next_pc<=retire_next_pc;
  rv_csr #(.ENABLE_C(ENABLE_C),.RESET_MTVEC(RESET_MTVEC)) csr(
    .clk(clk),.rst_n(rst_n),.read_addr(x.inst[31:20]),
    .read_write_intent(csr_intent),.read_data(csr_read),.illegal(csr_illegal),
    .write_en(wv && w.m.csr_write),.write_addr(w.m.csr_addr),.write_data(w.m.csr_data),
    .retire(retire_valid),.trap(trap_valid),.mret(m_return),
    .trap_pc(trap_pc),.trap_cause(trap_cause),.trap_value(trap_tval),
    .irq_external(irq_external),.irq_timer(irq_timer),.irq_software(irq_software),
    .irq_pending(irq_pending),.irq_cause(irq_cause),.mtvec(mtvec),.mepc(mepc));

  assign retire_valid=rst_n && wv;
  assign retire_pc=w.m.f.pc; assign retire_insn=w.m.f.raw;
  assign retire_next_pc=w.m.next_pc;
  assign retire_rd_we=retire_valid && w.m.reg_write && w.m.rd!=0;
  assign retire_rd=retire_rd_we?w.m.rd:5'b0;
  assign retire_rd_data=retire_rd_we?w.m.result:32'b0;
  assign retire_mem_addr=w.m.address;
  assign retire_mem_rmask=w.rmask; assign retire_mem_wmask=w.wmask;
  assign retire_mem_rdata=w.bus_rdata; assign retire_mem_wdata=w.bus_wdata;
  assign debug_load_use=dv && load_use;
  assign debug_mem_wait=mv && !m_done;
  assign debug_muldiv_wait=xv && !x_done;
  assign debug_redirect=redirect || id_redirect;
endmodule
