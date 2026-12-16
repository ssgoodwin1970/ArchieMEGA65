`timescale 1ns/1ps
// archie_sd_bridge.v unit test.
// fdc side: fdc1772's real 1 KB sector buffer (fdc1772_dpram) and its request
// logic (sd_rd/sd_wr cleared on sd_ack, s_odd second half on sd_ack falling).
// QNICE side: a model of the M2M firmware serving 512-byte blocks from a disk image.
// Test: read a 1 KB sector (2 blocks), check the buffer; change the buffer, write
// the sector to another place, check the disk image.
module tb;
reg clk = 0;  always #11.9 clk = ~clk;   // 42 MHz
reg qclk = 0; always #10   qclk = ~qclk; // 50 MHz
reg rst = 1;

// ---------------- disk image (QNICE side) ----------------
reg [7:0] disk [0:65535];
integer i;
initial for (i = 0; i < 65536; i = i + 1) disk[i] = (i * 7 + (i >> 8)) & 8'hFF;

// ---------------- fdc side ----------------
reg  [31:0] sec_lba;          // 1 KB sector number
reg         s_odd = 0;
wire [31:0] fdc_lba = {sec_lba[30:0], s_odd};
reg  [1:0]  fdc_rd = 0, fdc_wr = 0;
wire        ack;
wire [7:0]  baddr;
wire [15:0] bdout, bdin;
wire        bwr;
reg         sd_ackD = 0;
reg  [1:0]  pending = 0;      // 1 = read, 2 = write
reg  [1:0]  drv = 0;
reg         busy = 0;

// fdc1772's request state machine (simplified to the parts the bridge sees)
always @(posedge clk) begin
   sd_ackD <= ack;
   if (ack) begin fdc_rd <= 0; fdc_wr <= 0; end
   if (sd_ackD & ~ack) begin
      if (s_odd) begin busy <= 0; s_odd <= 0; end
      else begin
         s_odd <= 1;
         if (pending == 1) fdc_rd <= drv; else fdc_wr <= drv;
      end
   end
end

// fdc1772's 1 KB sector buffer
reg  [9:0] cpu_addr = 0; reg [7:0] cpu_wdata = 0; reg cpu_we = 0;
wire [7:0] cpu_q;
fdc1772_dpram #(10) fifo (
   .clock(clk),
   .address_a({s_odd, baddr}), .data_a(bdout), .wren_a(bwr & ack), .q_a(bdin),
   .address_b(cpu_addr), .data_b(cpu_wdata), .wren_b(cpu_we), .q_b(cpu_q));

// ---------------- QNICE / firmware model ----------------
wire [31:0] vd_lba;
wire [1:0]  vd_rd, vd_wr;
reg  [1:0]  vd_ack = 0;
reg  [13:0] vd_addr = 0;
reg  [7:0]  vd_dout = 0;
reg         vd_wr_s = 0;
wire [7:0]  vd_din;
integer n, base;
always @(posedge qclk) begin
   if (|vd_rd || |vd_wr) begin : serve
      reg [1:0] d; reg w;
      d = |vd_rd ? vd_rd : vd_wr; w = |vd_wr;
      base = vd_lba * 512;
      repeat (3) @(posedge qclk);
      vd_ack <= d;
      repeat (3) @(posedge qclk);
      for (n = 0; n < 512; n = n + 1) begin
         vd_addr <= n;
         if (!w) begin vd_dout <= disk[base + n]; @(posedge qclk); vd_wr_s <= 1; @(posedge qclk); vd_wr_s <= 0; end
         else begin repeat (3) @(posedge qclk); disk[base + n] = vd_din; end
      end
      @(posedge qclk); vd_ack <= 0;
      repeat (3) @(posedge qclk);
   end
end

archie_sd_bridge dut (
   .clk_sys(clk), .rst_sys(rst),
   .fdc_lba_i(fdc_lba), .fdc_rd_i(fdc_rd), .fdc_wr_i(fdc_wr), .fdc_ack_o(ack),
   .fdc_buff_addr_o(baddr), .fdc_buff_dout_o(bdout), .fdc_buff_wr_o(bwr), .fdc_buff_din_i(bdin),
   .clk_q(qclk), .rst_q(rst),
   .vd_lba_o(vd_lba), .vd_rd_o(vd_rd), .vd_wr_o(vd_wr), .vd_ack_i(vd_ack),
   .vd_buff_addr_i(vd_addr), .vd_buff_dout_i(vd_dout), .vd_buff_wr_i(vd_wr_s), .vd_buff_din_o(vd_din));

// ---------------- test ----------------
integer errs = 0, k;
task cpu_read(input [9:0] a, output [7:0] v);
   begin @(posedge clk) cpu_addr <= a; @(posedge clk); @(posedge clk); v = cpu_q; end
endtask
reg [7:0] v;
initial begin
   repeat (10) @(posedge clk); rst = 0;
   repeat (10) @(posedge clk);

   // read sector 5 of drive 1
   sec_lba = 5; drv = 2'b10; pending = 1; busy = 1; s_odd = 0;
   @(posedge clk) fdc_rd <= 2'b10;
   while (busy) @(posedge clk);
   for (k = 0; k < 1024; k = k + 1) begin
      cpu_read(k, v);
      if (v !== disk[5*1024 + k]) begin
         if (errs < 5) $display("READ MISMATCH byte %0d: got %h want %h", k, v, disk[5*1024 + k]);
         errs = errs + 1;
      end
   end
   $display("read test: %0d errors", errs);

   // change the buffer and write it as sector 9 of drive 0
   for (k = 0; k < 1024; k = k + 1) begin
      @(posedge clk) begin cpu_addr <= k; cpu_wdata <= k ^ 8'h5A; cpu_we <= 1; end
   end
   @(posedge clk) cpu_we <= 0;
   sec_lba = 9; drv = 2'b01; pending = 2; busy = 1; s_odd = 0;
   @(posedge clk) fdc_wr <= 2'b01;
   while (busy) @(posedge clk);
   repeat (2000) @(posedge clk);           // let the QNICE side finish the 2nd block
   for (k = 0; k < 1024; k = k + 1)
      if (disk[9*1024 + k] !== ((k ^ 8'h5A) & 8'hFF)) begin
         if (errs < 10) $display("WRITE MISMATCH byte %0d: got %h want %h", k, disk[9*1024 + k], (k ^ 8'h5A) & 8'hFF);
         errs = errs + 1;
      end
   // the neighbours must be untouched
   if (disk[8*1024 + 1023] !== ((((8*1024+1023)*7 + ((8*1024+1023) >> 8))) & 8'hFF)) errs = errs + 1;
   $display("after write test: %0d errors", errs);
   if (errs == 0) $display("SD BRIDGE TEST PASS"); else $display("SD BRIDGE TEST FAIL");
   $finish;
end

initial begin #20000000; $display("TIMEOUT"); $display("SD BRIDGE TEST FAIL"); $finish; end
endmodule
