`timescale 1ns/1ps
// Self-Designed White-Box UART Online Program Loader (Mode B)
// Protocol (Little-Endian, 8N1):
//   Magic[4B]      : 0x55, 0xAA, 0x52, 0x56 ("U\xAARV")
//   Cmd[1B]        : 0x01 = Write IMEM, 0x02 = Write DMEM, 0x03 = Boot/Release CPU
//   StartWord[2B]  : Starting 32-bit word index (0..16383)
//   WordCount[2B]  : Number of 32-bit words (N)
//   Payload[4*N B] : Raw 32-bit words (little-endian)
//   Checksum[2B]   : Unsigned 16-bit byte sum of [Cmd, StartWord, WordCount, Payload]
// Replies:
//   0x06 (ACK) on valid checksum; 0x15 (NAK) on invalid checksum or command.
module rv_uart_loader (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        force_prog_mode, // Optional hardware button (e.g. S5)
  // From shared UART RX
  input  logic        rx_valid,
  input  logic [7:0]  rx_data,
  // To shared UART TX (muxed when loader_active == 1)
  output logic        tx_start,
  output logic [7:0]  tx_data,
  input  logic        tx_busy,
  // Loader control & BRAM programming ports
  output logic        loader_active,
  output logic        imem_prog_we,
  output logic        dmem_prog_we,
  output logic [13:0] prog_waddr,
  output logic [31:0] prog_wdata
);
  localparam logic [7:0] MAGIC0 = 8'h55;
  localparam logic [7:0] MAGIC1 = 8'hAA;
  localparam logic [7:0] MAGIC2 = 8'h52; // 'R'
  localparam logic [7:0] MAGIC3 = 8'h56; // 'V'

  localparam logic [7:0] CMD_IMEM = 8'h01;
  localparam logic [7:0] CMD_DMEM = 8'h02;
  localparam logic [7:0] CMD_BOOT = 8'h03;

  localparam logic [7:0] RESP_ACK = 8'h06;
  localparam logic [7:0] RESP_NAK = 8'h15;

  typedef enum logic [3:0] {
    ST_MAGIC0   = 4'd0,
    ST_MAGIC1   = 4'd1,
    ST_MAGIC2   = 4'd2,
    ST_MAGIC3   = 4'd3,
    ST_CMD      = 4'd4,
    ST_ADDR_LO  = 4'd5,
    ST_ADDR_HI  = 4'd6,
    ST_CNT_LO   = 4'd7,
    ST_CNT_HI   = 4'd8,
    ST_DATA     = 4'd9,
    ST_CSUM_LO  = 4'd10,
    ST_CSUM_HI  = 4'd11,
    ST_SEND_RSP = 4'd12,
    ST_WAIT_TX  = 4'd13
  } state_t;

  state_t      state;
  logic        active_reg;
  logic [7:0]  cmd_reg;
  logic [15:0] cur_word_addr;
  logic [15:0] words_left;
  logic [1:0]  byte_idx;
  logic [31:0] word_buf;
  logic [15:0] csum_acc;
  logic [7:0]  csum_lo_rx;
  logic [7:0]  resp_byte;
  logic        boot_after_tx;

  assign loader_active = active_reg || force_prog_mode;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state         <= ST_MAGIC0;
      active_reg    <= 1'b0;
      cmd_reg       <= 8'd0;
      cur_word_addr <= 16'd0;
      words_left    <= 16'd0;
      byte_idx      <= 2'd0;
      word_buf      <= 32'd0;
      csum_acc      <= 16'd0;
      csum_lo_rx    <= 8'd0;
      resp_byte     <= RESP_ACK;
      boot_after_tx <= 1'b0;
      tx_start      <= 1'b0;
      tx_data       <= 8'd0;
      imem_prog_we  <= 1'b0;
      dmem_prog_we  <= 1'b0;
      prog_waddr    <= 14'd0;
      prog_wdata    <= 32'd0;
    end else begin
      tx_start     <= 1'b0;
      imem_prog_we <= 1'b0;
      dmem_prog_we <= 1'b0;

      if (force_prog_mode) begin
        active_reg <= 1'b1;
      end

      case (state)
        ST_MAGIC0: begin
          if (rx_valid && rx_data == MAGIC0) state <= ST_MAGIC1;
        end
        ST_MAGIC1: begin
          if (rx_valid) begin
            if (rx_data == MAGIC1)      state <= ST_MAGIC2;
            else if (rx_data == MAGIC0) state <= ST_MAGIC1;
            else                        state <= ST_MAGIC0;
          end
        end
        ST_MAGIC2: begin
          if (rx_valid) begin
            if (rx_data == MAGIC2)      state <= ST_MAGIC3;
            else if (rx_data == MAGIC0) state <= ST_MAGIC1;
            else                        state <= ST_MAGIC0;
          end
        end
        ST_MAGIC3: begin
          if (rx_valid) begin
            if (rx_data == MAGIC3) begin
              active_reg <= 1'b1; // Immediately freeze CPU and take over bus/UART
              state      <= ST_CMD;
            end else if (rx_data == MAGIC0) begin
              state <= ST_MAGIC1;
            end else begin
              state <= ST_MAGIC0;
            end
          end
        end
        ST_CMD: begin
          if (rx_valid) begin
            cmd_reg  <= rx_data;
            csum_acc <= {8'd0, rx_data};
            state    <= ST_ADDR_LO;
          end
        end
        ST_ADDR_LO: begin
          if (rx_valid) begin
            cur_word_addr[7:0] <= rx_data;
            csum_acc           <= csum_acc + {8'd0, rx_data};
            state              <= ST_ADDR_HI;
          end
        end
        ST_ADDR_HI: begin
          if (rx_valid) begin
            cur_word_addr[15:8] <= rx_data;
            csum_acc            <= csum_acc + {8'd0, rx_data};
            state               <= ST_CNT_LO;
          end
        end
        ST_CNT_LO: begin
          if (rx_valid) begin
            words_left[7:0] <= rx_data;
            csum_acc        <= csum_acc + {8'd0, rx_data};
            state           <= ST_CNT_HI;
          end
        end
        ST_CNT_HI: begin
          if (rx_valid) begin
            logic [15:0] total_words;
            total_words      = {rx_data, words_left[7:0]};
            words_left[15:8] <= rx_data;
            csum_acc         <= csum_acc + {8'd0, rx_data};
            byte_idx         <= 2'd0;
            if (total_words == 16'd0) begin
              state <= ST_CSUM_LO;
            end else begin
              state <= ST_DATA;
            end
          end
        end
        ST_DATA: begin
          if (rx_valid) begin
            csum_acc <= csum_acc + {8'd0, rx_data};
            case (byte_idx)
              2'd0: begin word_buf[7:0]   <= rx_data; byte_idx <= 2'd1; end
              2'd1: begin word_buf[15:8]  <= rx_data; byte_idx <= 2'd2; end
              2'd2: begin word_buf[23:16] <= rx_data; byte_idx <= 2'd3; end
              2'd3: begin
                byte_idx <= 2'd0;
                if (cur_word_addr < 16'd16384) begin
                  prog_waddr   <= cur_word_addr[13:0];
                  prog_wdata   <= {rx_data, word_buf[23:0]};
                  imem_prog_we <= (cmd_reg == CMD_IMEM);
                  dmem_prog_we <= (cmd_reg == CMD_DMEM);
                end
                cur_word_addr <= cur_word_addr + 16'd1;
                if (words_left == 16'd1) begin
                  words_left <= 16'd0;
                  state      <= ST_CSUM_LO;
                end else begin
                  words_left <= words_left - 16'd1;
                end
              end
            endcase
          end
        end
        ST_CSUM_LO: begin
          if (rx_valid) begin
            csum_lo_rx <= rx_data;
            state      <= ST_CSUM_HI;
          end
        end
        ST_CSUM_HI: begin
          if (rx_valid) begin
            logic [15:0] rx_csum;
            logic        cmd_ok;
            rx_csum = {rx_data, csum_lo_rx};
            cmd_ok  = (cmd_reg == CMD_IMEM) || (cmd_reg == CMD_DMEM) || (cmd_reg == CMD_BOOT);
            if (cmd_ok && (rx_csum == csum_acc)) begin
              resp_byte     <= RESP_ACK;
              boot_after_tx <= (cmd_reg == CMD_BOOT);
            end else begin
              resp_byte     <= RESP_NAK;
              boot_after_tx <= 1'b0;
            end
            state <= ST_SEND_RSP;
          end
        end
        ST_SEND_RSP: begin
          if (!tx_busy) begin
            tx_data  <= resp_byte;
            tx_start <= 1'b1;
            state    <= ST_WAIT_TX;
          end
        end
        ST_WAIT_TX: begin
          // Wait one cycle for tx_busy to rise, then wait for transmission to complete
          if (!tx_start && !tx_busy) begin
            if (boot_after_tx && !force_prog_mode) begin
              active_reg <= 1'b0; // Release CPU to boot new firmware at PC=0
            end
            boot_after_tx <= 1'b0;
            state         <= ST_MAGIC0;
          end
        end
        default: state <= ST_MAGIC0;
      endcase
    end
  end
endmodule
