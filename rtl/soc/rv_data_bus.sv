`timescale 1ns/1ps
// Minisys-RV Data Bus Router & APB4 Wrapper
// Routes:
//   0x0000_0000 .. 0x0000_FFFF -> 64 KiB DMEM
//   0xFFFF_FC00 .. 0xFFFF_FFFF -> 1 KiB APB4 MMIO Peripherals
//   All other addresses        -> Immediate Load/Store Access Fault (d_error = 1)
module rv_data_bus (
  input  logic        clk,
  input  logic        rst_n,
  // From rv_core
  input  logic        core_req,
  input  logic        core_write,
  input  logic [31:0] core_addr,
  input  logic [31:0] core_wdata,
  input  logic [3:0]  core_wstrb,
  input  logic [1:0]  core_size,
  output logic        core_ready,
  output logic        core_error,
  output logic [31:0] core_rdata,
  // To DMEM (0x0000_0000 .. 0x0000_FFFF)
  output logic        dmem_req,
  output logic        dmem_write,
  output logic [31:0] dmem_addr,
  output logic [31:0] dmem_wdata,
  output logic [3:0]  dmem_wstrb,
  input  logic        dmem_ready,
  input  logic        dmem_error,
  input  logic [31:0] dmem_rdata,
  // To APB4 Peripherals (0xFFFF_FC00 .. 0xFFFF_FFFF)
  output logic        apb_psel,
  output logic        apb_penable,
  output logic        apb_pwrite,
  output logic [31:0] apb_paddr,
  output logic [31:0] apb_pwdata,
  output logic [3:0]  apb_pstrb,
  output logic [1:0]  apb_psize,
  input  logic        apb_pready,
  input  logic        apb_pslverr,
  input  logic [31:0] apb_prdata
);
  wire sel_dmem = (core_addr[31:16] == 16'h0000);
  wire sel_mmio = (core_addr[31:10] == 22'h3FFFFF); // 0xFFFF_FC00 .. 0xFFFF_FFFF
  wire sel_err  = !sel_dmem && !sel_mmio;

  assign dmem_req   = core_req && sel_dmem;
  assign dmem_write = core_write;
  assign dmem_addr  = core_addr;
  assign dmem_wdata = core_wdata;
  assign dmem_wstrb = core_wstrb;

  logic        apb_req;
  logic        apb_ready;
  logic        apb_error;
  logic [31:0] apb_rdata;

  assign apb_req = core_req && sel_mmio;

  // Latch transfer size alongside APB setup phase so 16-bit vs 32-bit reads
  // never accidentally clear adjacent halfword status flags.
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      apb_psize <= 2'd2;
    end else if (apb_req && !apb_psel) begin
      apb_psize <= core_size;
    end
  end

  rv_apb_bridge u_apb_bridge (
    .clk     (clk),
    .rst_n   (rst_n),
    .req     (apb_req),
    .write   (core_write),
    .addr    (core_addr),
    .wdata   (core_wdata),
    .wstrb   (core_wstrb),
    .ready   (apb_ready),
    .error   (apb_error),
    .rdata   (apb_rdata),
    .psel    (apb_psel),
    .penable (apb_penable),
    .pwrite  (apb_pwrite),
    .paddr   (apb_paddr),
    .pwdata  (apb_pwdata),
    .pstrb   (apb_pstrb),
    .pready  (apb_pready),
    .pslverr (apb_pslverr),
    .prdata  (apb_prdata)
  );

  always_comb begin
    if (sel_dmem) begin
      core_ready = dmem_ready;
      core_error = dmem_error;
      core_rdata = dmem_rdata;
    end else if (sel_mmio) begin
      core_ready = apb_ready;
      core_error = apb_error;
      core_rdata = apb_rdata;
    end else begin
      core_ready = core_req;
      core_error = core_req;
      core_rdata = 32'b0;
    end
  end
endmodule
