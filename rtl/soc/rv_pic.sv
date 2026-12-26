`timescale 1ns/1ps
// 5-Source Programmable Interrupt Controller (PIC, 0xFFFF_FC80 .. 0xFFFF_FC8F)
// Supports both 16-bit halfword (lhu/sh) and simultaneous 32-bit word (lw/sw) accesses.
// Sources:
//   [0] TIMER0   (level from CNT0 status)
//   [1] TIMER1   (level from CNT1 status)
//   [2] KEYPAD   (level from 4x4 keypad key_valid)
//   [3] UART_RX  (level from UART rx_valid)
//   [4] BUTTON   (rising-edge latched from debounced push buttons, cleared via PIC_ACK)
// Routing:
//   pic_group[i] == 0 -> Channel 0 (rv_core.irq_timer, mcause=0x80000007 -> interruptServer0)
//   pic_group[i] == 1 -> Channel 1 (rv_core.irq_external, mcause=0x8000000B -> interruptServer1)
module rv_pic (
  input  logic        clk,
  input  logic        rst_n,
  // Interrupt inputs
  input  logic        irq_timer0,
  input  logic        irq_timer1,
  input  logic        irq_keypad,
  input  logic        irq_uart_rx,
  input  logic [4:0]  btn_debounced,
  // Dual-halfword register access interface (supports both 16-bit and 32-bit APB transfers)
  input  logic        we_even,
  input  logic [2:0]  haddr_lo,  // 0:FC80 (PENDING), 2:FC84 (GROUP), 4:FC88 (TOP)
  input  logic [15:0] wdata_even,
  input  logic        we_odd,
  input  logic [2:0]  haddr_hi,  // 1:FC82 (ENABLE),  3:FC86 (ACK)
  input  logic [15:0] wdata_odd,
  output logic [15:0] rdata_lo,
  output logic [15:0] rdata_hi,
  // Outputs to rv_core
  output logic        core_irq_timer,
  output logic        core_irq_external
);
  logic [4:0] btn_prev;
  logic       btn_edge_latched;
  logic [4:0] pic_enable;
  logic [4:0] pic_group;

  wire btn_any_rise = |(btn_debounced & (~btn_prev));
  wire [4:0] pending = {btn_edge_latched, irq_uart_rx, irq_keypad, irq_timer1, irq_timer0};
  wire [4:0] active  = pending & pic_enable;

  assign core_irq_timer    = |(active & (~pic_group));
  assign core_irq_external = |(active & pic_group);

  logic [15:0] top_id;
  always_comb begin
    if      (active[0]) top_id = 16'd0;
    else if (active[1]) top_id = 16'd1;
    else if (active[2]) top_id = 16'd2;
    else if (active[3]) top_id = 16'd3;
    else if (active[4]) top_id = 16'd4;
    else                top_id = 16'hFFFF;
  end

  always_comb begin
    case (haddr_lo)
      3'd0: rdata_lo = {11'd0, pending};
      3'd1: rdata_lo = {11'd0, pic_enable};
      3'd2: rdata_lo = {11'd0, pic_group};
      3'd4: rdata_lo = top_id;
      default: rdata_lo = 16'd0;
    endcase
    case (haddr_hi)
      3'd0: rdata_hi = {11'd0, pending};
      3'd1: rdata_hi = {11'd0, pic_enable};
      3'd2: rdata_hi = {11'd0, pic_group};
      3'd4: rdata_hi = top_id;
      default: rdata_hi = 16'd0;
    endcase
  end

  wire ack_btn_even = we_even && (haddr_lo == 3'd3) && wdata_even[4];
  wire ack_btn_odd  = we_odd  && (haddr_hi == 3'd3) && wdata_odd[4];

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      btn_prev         <= 5'd0;
      btn_edge_latched <= 1'b0;
      pic_enable       <= 5'd0;
      pic_group        <= 5'b11100; // Default: TIMER0/1 -> Ch0, KEYPAD/UART/BTN -> Ch1
    end else begin
      btn_prev <= btn_debounced;
      if (btn_any_rise) begin
        btn_edge_latched <= 1'b1;
      end else if (ack_btn_even || ack_btn_odd) begin
        btn_edge_latched <= 1'b0;
      end

      if (we_even) begin
        case (haddr_lo)
          3'd1: pic_enable <= wdata_even[4:0];
          3'd2: pic_group  <= wdata_even[4:0];
          default: ;
        endcase
      end
      if (we_odd) begin
        case (haddr_hi)
          3'd1: pic_enable <= wdata_odd[4:0];
          3'd2: pic_group  <= wdata_odd[4:0];
          default: ;
        endcase
      end
    end
  end
endmodule
