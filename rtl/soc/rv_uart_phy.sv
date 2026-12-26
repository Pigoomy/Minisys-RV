`timescale 1ns/1ps
// 8N1 Full-Duplex UART Physical Transceiver
// Synchronizes rx_pin, samples at bit center, and transmits 1 start + 8 data + 1 stop bit.
module rv_uart_phy (
  input  logic        clk,
  input  logic        rst_n,
  input  logic [15:0] baud_div,   // Clocks per bit (>= 4; 434 for 115200 @ 50 MHz)
  input  logic        rx_pin,
  output logic        tx_pin,
  output logic        rx_valid,   // 1-cycle pulse when rx_data is ready
  output logic [7:0]  rx_data,
  input  logic        tx_start,
  input  logic [7:0]  tx_data,
  output logic        tx_busy
);
  wire [15:0] eff_div  = (baud_div < 16'd4) ? 16'd4 : baud_div;
  wire [15:0] half_div = eff_div >> 1;

  // 2-stage synchronizer on external UART_RX
  logic rx_sync0, rx_sync1;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rx_sync0 <= 1'b1;
      rx_sync1 <= 1'b1;
    end else begin
      rx_sync0 <= rx_pin;
      rx_sync1 <= rx_sync0;
    end
  end

  // ---------------- Receiver ----------------
  typedef enum logic [1:0] {
    RX_IDLE  = 2'd0,
    RX_START = 2'd1,
    RX_DATA  = 2'd2,
    RX_STOP  = 2'd3
  } rx_state_t;

  rx_state_t   rx_state;
  logic [15:0] rx_cnt;
  logic [2:0]  rx_bit_idx;
  logic [7:0]  rx_shift;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rx_state   <= RX_IDLE;
      rx_cnt     <= 16'd0;
      rx_bit_idx <= 3'd0;
      rx_shift   <= 8'd0;
      rx_data    <= 8'd0;
      rx_valid   <= 1'b0;
    end else begin
      rx_valid <= 1'b0;
      case (rx_state)
        RX_IDLE: begin
          if (!rx_sync1) begin
            rx_state <= RX_START;
            rx_cnt   <= 16'd0;
          end
        end
        RX_START: begin
          if (rx_cnt == half_div - 16'd1) begin
            if (!rx_sync1) begin
              rx_state   <= RX_DATA;
              rx_cnt     <= 16'd0;
              rx_bit_idx <= 3'd0;
            end else begin
              rx_state <= RX_IDLE; // Glitch rejected
            end
          end else begin
            rx_cnt <= rx_cnt + 16'd1;
          end
        end
        RX_DATA: begin
          if (rx_cnt == eff_div - 16'd1) begin
            rx_cnt                 <= 16'd0;
            rx_shift[rx_bit_idx]   <= rx_sync1;
            if (rx_bit_idx == 3'd7) begin
              rx_state <= RX_STOP;
            end else begin
              rx_bit_idx <= rx_bit_idx + 3'd1;
            end
          end else begin
            rx_cnt <= rx_cnt + 16'd1;
          end
        end
        RX_STOP: begin
          if (rx_cnt == eff_div - 16'd1) begin
            rx_cnt   <= 16'd0;
            rx_state <= RX_IDLE;
            if (rx_sync1) begin
              rx_data  <= rx_shift;
              rx_valid <= 1'b1;
            end
          end else begin
            rx_cnt <= rx_cnt + 16'd1;
          end
        end
      endcase
    end
  end

  // ---------------- Transmitter ----------------
  logic [9:0]  tx_shift     = 10'h3FF;
  logic [3:0]  tx_bits_left = 4'd0;
  logic [15:0] tx_cnt       = 16'd0;

  assign tx_busy = (tx_bits_left != 4'd0);
  assign tx_pin  = tx_busy ? tx_shift[0] : 1'b1;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      tx_shift     <= 10'h3FF;
      tx_bits_left <= 4'd0;
      tx_cnt       <= 16'd0;
    end else if (!tx_busy) begin
      if (tx_start) begin
        tx_shift     <= {1'b1, tx_data, 1'b0}; // Stop(1), Data[7:0], Start(0)
        tx_bits_left <= 4'd10;
        tx_cnt       <= 16'd0;
      end
    end else begin
      if (tx_cnt == eff_div - 16'd1) begin
        tx_cnt       <= 16'd0;
        tx_shift     <= {1'b1, tx_shift[9:1]};
        tx_bits_left <= tx_bits_left - 4'd1;
      end else begin
        tx_cnt <= tx_cnt + 16'd1;
      end
    end
  end
endmodule
