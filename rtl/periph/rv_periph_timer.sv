`timescale 1ns/1ps
// Dual 16-bit Programmable Timer / Counter CNT0 & CNT1 (0xFFFF_FC20 .. 0xFFFF_FC26)
// Follows Minisys course register specification:
//   0xFC20 / 0xFC22 : Write = Mode ([0] 0:Timer/1:Counter, [1] 0:One-shot/1:Repeat, [3:2] Prescale)
//                     Read  = Status ([15] Running, [1] Count done, [0] Timer done; read-to-clear [1:0])
//   0xFC24 / 0xFC26 : Write = Load initial value & start
//                     Read  = Current 16-bit counter value
module rv_periph_timer #(
  parameter int CYCLES_PER_US = 50,
  parameter int CYCLES_PER_MS = 50000
)(
  input  logic        clk,
  input  logic        rst_n,
  input  logic        pulse0_in,
  input  logic        pulse1_in,
  // Channel 0 (0xFC20 / 0xFC24)
  input  logic        we_csr0,
  input  logic        re_csr0,
  input  logic [15:0] wdata_csr0,
  output logic [15:0] rdata_csr0,
  input  logic        we_val0,
  input  logic [15:0] wdata_val0,
  output logic [15:0] rdata_val0,
  // Channel 1 (0xFC22 / 0xFC26)
  input  logic        we_csr1,
  input  logic        re_csr1,
  input  logic [15:0] wdata_csr1,
  output logic [15:0] rdata_csr1,
  input  logic        we_val1,
  input  logic [15:0] wdata_val1,
  output logic [15:0] rdata_val1,
  // Outputs
  output logic        cout0_n,
  output logic        cout1_n,
  output logic        irq_timer0,
  output logic        irq_timer1
);
  logic [1:0] pulse_prev;
  wire  [1:0] pulse_cur  = {pulse1_in, pulse0_in};
  wire  [1:0] pulse_rise = pulse_cur & (~pulse_prev);

  logic        mode_cnt [0:1];
  logic        mode_rep [0:1];
  logic [1:0]  mode_psc [0:1];
  logic        running  [0:1];
  logic        stat_t   [0:1];
  logic        stat_c   [0:1];
  logic [15:0] init_val [0:1];
  logic [15:0] curr_val [0:1];
  logic [15:0] psc_cnt  [0:1];
  logic        cout_reg [0:1];

  wire [1:0] we_csr = {we_csr1, we_csr0};
  wire [1:0] re_csr = {re_csr1, re_csr0};
  wire [1:0] we_val = {we_val1, we_val0};
  wire [15:0] w_csr [0:1] = '{wdata_csr0, wdata_csr1};
  wire [15:0] w_val [0:1] = '{wdata_val0, wdata_val1};

  assign rdata_csr0 = {running[0], 13'd0, stat_c[0], stat_t[0]};
  assign rdata_csr1 = {running[1], 13'd0, stat_c[1], stat_t[1]};
  assign rdata_val0 = curr_val[0];
  assign rdata_val1 = curr_val[1];

  assign cout0_n    = cout_reg[0];
  assign cout1_n    = cout_reg[1];
  assign irq_timer0 = stat_t[0] || stat_c[0];
  assign irq_timer1 = stat_t[1] || stat_c[1];

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      pulse_prev <= 2'b00;
      for (int i = 0; i < 2; i++) begin
        mode_cnt[i] <= 1'b0;
        mode_rep[i] <= 1'b0;
        mode_psc[i] <= 2'b00;
        running[i]  <= 1'b0;
        stat_t[i]   <= 1'b0;
        stat_c[i]   <= 1'b0;
        init_val[i] <= 16'd0;
        curr_val[i] <= 16'd0;
        psc_cnt[i]  <= 16'd0;
        cout_reg[i] <= 1'b1;
      end
    end else begin
      pulse_prev <= pulse_cur;
      for (int i = 0; i < 2; i++) begin
        cout_reg[i] <= 1'b1;

        if (re_csr[i]) begin
          stat_t[i] <= 1'b0;
          stat_c[i] <= 1'b0;
        end

        if (we_csr[i]) begin
          mode_cnt[i] <= w_csr[i][0];
          mode_rep[i] <= w_csr[i][1];
          mode_psc[i] <= w_csr[i][3:2];
          running[i]  <= 1'b0;
          stat_t[i]   <= 1'b0;
          stat_c[i]   <= 1'b0;
          psc_cnt[i]  <= 16'd0;
        end else if (we_val[i]) begin
          init_val[i] <= w_val[i];
          curr_val[i] <= w_val[i];
          psc_cnt[i]  <= 16'd0;
          running[i]  <= (w_val[i] != 16'd0);
        end else if (running[i]) begin
          if (!mode_cnt[i]) begin
            // Timer mode
            int unsigned psc_limit;
            case (mode_psc[i])
              2'b01:   psc_limit = CYCLES_PER_US;
              2'b10:   psc_limit = CYCLES_PER_MS;
              default: psc_limit = 1;
            endcase
            if (psc_cnt[i] + 16'd1 >= psc_limit[15:0]) begin
              psc_cnt[i] <= 16'd0;
              if (curr_val[i] <= 16'd1) begin
                stat_t[i]   <= 1'b1;
                cout_reg[i] <= 1'b0; // 1-cycle active-low pulse
                if (mode_rep[i]) begin
                  curr_val[i] <= init_val[i];
                end else begin
                  curr_val[i] <= 16'd0;
                  running[i]  <= 1'b0;
                end
              end else begin
                curr_val[i] <= curr_val[i] - 16'd1;
              end
            end else begin
              psc_cnt[i] <= psc_cnt[i] + 16'd1;
            end
          end else begin
            // External pulse counter mode
            if (pulse_rise[i]) begin
              if (curr_val[i] <= 16'd1) begin
                stat_c[i] <= 1'b1;
                if (mode_rep[i]) begin
                  curr_val[i] <= init_val[i];
                end else begin
                  curr_val[i] <= 16'd0;
                  running[i]  <= 1'b0;
                end
              end else begin
                curr_val[i] <= curr_val[i] - 16'd1;
              end
            end
          end
        end
      end
    end
  end
endmodule
