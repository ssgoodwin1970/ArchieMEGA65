// Testbench: archie_hdd + the real Archie_MiSTer ide.v
//
// A "CPU" model drives ide.v's task file like the RISC OS IDE driver would, a
// "firmware" model in the QNICE clock domain serves sectors from a RAM disk.

`timescale 1ns / 1ps

module tb;

reg clk_sys = 0; always #11.9 clk_sys = ~clk_sys;   // ~42 MHz
reg clk_q   = 0; always #10   clk_q   = ~clk_q;     // 50 MHz

reg rst_sys = 1;
reg ide_rst_n = 0;

// ---------------------------------------------------------------- ide.v
reg  [2:0]  io_address = 0;
reg         io_read = 0, io_write = 0;
reg  [15:0] io_wdata = 0;
wire [31:0] io_readdata;
wire [2:0]  ide_req;
wire [4:0]  mg_addr;
wire        mg_wr, mg_rd;
wire [15:0] mg_wdata, mg_rdata;
wire        irq, drq;

ide ide
(
   .clk(clk_sys), .rst_n(ide_rst_n),
   .irq(irq), .drq(drq), .use_fast(1'b0), .no_data(), .drive_en(),
   .io_address({1'b0, io_address}), .io_read(io_read), .io_readdata(io_readdata),
   .io_write(io_write), .io_writedata({16'd0, io_wdata}), .io_32(1'b0), .io_wait(),
   .request(ide_req),
   .mgmt_address(mg_addr[3:0]), .mgmt_write(~mg_addr[4] & mg_wr), .mgmt_writedata(mg_wdata),
   .mgmt_read(~mg_addr[4] & mg_rd), .mgmt_readdata(mg_rdata)
);

// ---------------------------------------------------------------- DUT
reg  [1:0]  img_mounted = 0;
reg  [31:0] img_size = 0;
reg         q_ce = 0, q_we = 0;
reg  [11:0] q_addr = 0;
reg  [15:0] q_wdata = 0;
wire [15:0] q_rdata;

archie_hdd dut
(
   .clk_sys(clk_sys), .rst_sys(rst_sys),
   .img_mounted_i(img_mounted), .img_size_i(img_size),
   .ide_req_i(ide_req),
   .ide_address_o(mg_addr), .ide_write_o(mg_wr), .ide_writedata_o(mg_wdata),
   .ide_read_o(mg_rd), .ide_readdata_i(mg_rdata),
   .busy_o(),
   .clk_q(clk_q), .q_ce_i(q_ce), .q_we_i(q_we), .q_addr_i(q_addr), .q_data_i(q_wdata),
   .q_data_o(q_rdata)
);

// ---------------------------------------------------------------- RAM disk
localparam SECTORS = 8192;                 // 4 MB
reg [7:0] disk [0:SECTORS*512-1];
integer n;
initial for (n = 0; n < SECTORS*512; n = n + 1) disk[n] = (n * 7 + (n >> 9) * 13) & 8'hFF;

function [15:0] dword(input integer lba, input integer w);
   dword = {disk[lba*512 + 2*w + 1], disk[lba*512 + 2*w]};
endfunction

// ---------------------------------------------------------------- firmware model
integer fw_reqs = 0, fw_rd = 0, fw_wr = 0;
reg [15:0] st, lo, hi;
integer lba, b;
task q_write(input [11:0] a, input [15:0] d);
   begin
      @(posedge clk_q); q_addr <= a; q_wdata <= d; q_ce <= 1; q_we <= 1;
      @(posedge clk_q); q_ce <= 0; q_we <= 0;
   end
endtask
task q_read(input [11:0] a, output [15:0] d);
   begin
      @(posedge clk_q); q_addr <= a; q_ce <= 1; q_we <= 0;
      @(posedge clk_q); #1 d = q_rdata; q_ce <= 0;
   end
endtask

initial begin
   #5000;
   forever begin
      q_read(12'h200, st);
      if (st[0]) begin
         q_read(12'h201, lo);
         q_read(12'h202, hi);
         lba = {hi, lo};
         fw_reqs = fw_reqs + 1;
         if (st[2]) $display("FAIL: request for drive 1");
         repeat (20) @(posedge clk_q);
         if (!st[1]) begin
            fw_rd = fw_rd + 1;
            for (b = 0; b < 512; b = b + 1) q_write(b[11:0], {8'h00, disk[lba*512 + b]});
         end else begin
            fw_wr = fw_wr + 1;
            for (b = 0; b < 512; b = b + 1) begin
               q_read(b[11:0], lo);
               disk[lba*512 + b] = lo[7:0];
            end
         end
         q_write(12'h203, 16'h0001);
      end
   end
end

// ---------------------------------------------------------------- CPU model
integer errors = 0;
reg [15:0] rd;

task cpu_wr(input [2:0] a, input [7:0] d);
   begin
      @(posedge clk_sys); io_address <= a; io_wdata <= {8'h00, d}; io_write <= 1;
      repeat (3) @(posedge clk_sys); io_write <= 0;
      repeat (3) @(posedge clk_sys);
   end
endtask
task cpu_wr16(input [15:0] d);
   begin
      @(posedge clk_sys); io_address <= 0; io_wdata <= d; io_write <= 1;
      repeat (3) @(posedge clk_sys); io_write <= 0;
      repeat (3) @(posedge clk_sys);
   end
endtask
task cpu_rd(input [2:0] a, output [15:0] d);
   begin
      @(posedge clk_sys); io_address <= a; io_read <= 1;
      repeat (3) @(posedge clk_sys); d = io_readdata[15:0]; io_read <= 0;
      repeat (3) @(posedge clk_sys);
   end
endtask

// wait until BSY = 0; returns status
task wait_ready(output [7:0] s);
   integer t;
   begin
      t = 0;
      cpu_rd(7, rd);
      while (rd[7] && t < 200000) begin cpu_rd(7, rd); t = t + 1; end
      if (t >= 200000) begin $display("FAIL: timeout waiting for !BSY"); errors = errors + 1; end
      s = rd[7:0];
   end
endtask

task check(input integer cond, input [8*64-1:0] msg);
   begin
      if (!cond) begin $display("FAIL: %0s", msg); errors = errors + 1; end
   end
endtask

task set_chs(input [7:0] drvhead, input [15:0] cyl, input [7:0] sec, input [7:0] cnt);
   begin
      cpu_wr(6, drvhead);
      cpu_wr(2, cnt);
      cpu_wr(3, sec);
      cpu_wr(4, cyl[7:0]);
      cpu_wr(5, cyl[15:8]);
   end
endtask

// read `cnt` sectors after the command was issued, compare with disk at lba0
task read_sectors(input integer lba0, input integer cnt);
   integer k, w, bad;
   reg [7:0] s;
   begin
      bad = 0;
      for (k = 0; k < cnt; k = k + 1) begin
         wait_ready(s);
         if (!s[3] || s[0]) begin
            $display("FAIL: read lba %0d: status %02h", lba0 + k, s); errors = errors + 1; bad = 1;
            k = cnt;
         end else
         for (w = 0; w < 256; w = w + 1) begin
            cpu_rd(0, rd);
            if (rd !== dword(lba0 + k, w)) begin
               if (bad < 4) $display("FAIL: lba %0d word %0d: %04h != %04h", lba0 + k, w, rd, dword(lba0 + k, w));
               bad = bad + 1;
            end
         end
      end
      if (bad) errors = errors + 1;
   end
endtask

// write `cnt` sectors of pattern `seed`
task write_sectors(input integer cnt, input [7:0] seed);
   integer k, w;
   reg [7:0] s;
   begin
      for (k = 0; k < cnt; k = k + 1) begin
         wait_ready(s);
         if (!s[3] || s[0]) begin
            $display("FAIL: write block %0d: status %02h", k, s); errors = errors + 1;
            k = cnt;
         end else
         for (w = 0; w < 256; w = w + 1) cpu_wr16({seed + k[7:0], w[7:0]} ^ 16'h5A00);
      end
   end
endtask

function [15:0] wpat(input integer k, input integer w, input [7:0] seed);
   wpat = {seed + k[7:0], w[7:0]} ^ 16'h5A00;
endfunction

integer k, w, t;
reg [7:0] s;
reg [15:0] idw [0:255];

initial begin
   $display("archie_hdd test");
   repeat (10) @(posedge clk_sys);
   rst_sys <= 0;
   repeat (50) @(posedge clk_sys);

   // mount a 4 MB image as master
   img_size <= SECTORS * 512;
   @(posedge clk_sys); img_mounted <= 2'b01;
   @(posedge clk_sys); img_mounted <= 2'b00;
   repeat (100) @(posedge clk_sys);
   ide_rst_n <= 1;                     // Archie reset ends: ide.v requests "reset"

   wait_ready(s);
   check(s == 8'h50, "status after reset");
   cpu_rd(4, rd); check(rd[7:0] == 8'h00, "cyl lo after reset (present)");
   cpu_rd(3, rd); check(rd[7:0] == 8'h01, "sector after reset");

   // ---- IDENTIFY
   cpu_wr(6, 8'hA0);
   cpu_wr(7, 8'hEC);
   wait_ready(s);
   check(s[3] && !s[0], "identify DRQ");
   for (w = 0; w < 256; w = w + 1) begin cpu_rd(0, rd); idw[w] = rd; end
   check(idw[0] == 16'h0040, "id word 0");
   check(idw[1] == 16'd32, "id cylinders (ide.cpp calc_geometry: 32/4/63)");
   check(idw[3] == 16'd4 && idw[6] == 16'd63 && idw[4] == 16'd32256, "id heads/spt");
   check(idw[60] == SECTORS && idw[61] == 0, "id lba28 total");
   check(idw[10] == 16'h414F && idw[27] == 16'h2020, "id strings");
   wait_ready(s);
   check(s == 8'h40, "status after identify data");

   // ---- INITIALIZE DEVICE PARAMETERS: 4 heads, 32 sectors
   cpu_wr(2, 8'd32);
   cpu_wr(6, 8'hA3);
   cpu_wr(7, 8'h91);
   wait_ready(s);
   check(s == 8'h50, "status after 91");

   // ---- READ (CHS) cyl 1 head 2 sector 5, 3 sectors -> lba 196
   set_chs(8'hA2, 16'd1, 8'd5, 8'd3);
   cpu_wr(7, 8'h20);
   read_sectors(196, 3);
   wait_ready(s);
   check(s == 8'h40, "status after CHS read");
   cpu_rd(3, rd); check(rd[7:0] == 8'd7, "CHS put_lba sector");
   cpu_rd(6, rd); check(rd[3:0] == 4'd2, "CHS put_lba head");
   cpu_rd(4, rd); check(rd[7:0] == 8'd1, "CHS put_lba cylinder");
   cpu_rd(2, rd); check(rd[7:0] == 8'd0, "sector count 0");

   // ---- SET MULTIPLE 4, READ MULTIPLE (LBA) 1000, 6 sectors
   cpu_wr(2, 8'd4);
   cpu_wr(7, 8'hC6);
   wait_ready(s);
   check(s == 8'h50, "status after C6");
   cpu_wr(6, 8'hE0);                  // LBA, lba[27:24] = 0
   cpu_wr(2, 8'd6);
   cpu_wr(3, 8'hE8);                  // 1000 = 0x3E8
   cpu_wr(4, 8'h03);
   cpu_wr(5, 8'h00);
   cpu_wr(7, 8'hC4);
   // block 1: 4 sectors, block 2: 2 sectors
   wait_ready(s);
   check(s[3], "C4 block 1 DRQ");
   for (k = 0; k < 4; k = k + 1) for (w = 0; w < 256; w = w + 1) begin
      cpu_rd(0, rd);
      if (rd !== dword(1000 + k, w)) begin errors = errors + 1; if (w == 0) $display("FAIL: C4 lba %0d", 1000 + k); end
   end
   wait_ready(s);
   check(s[3], "C4 block 2 DRQ");
   for (k = 4; k < 6; k = k + 1) for (w = 0; w < 256; w = w + 1) begin
      cpu_rd(0, rd);
      if (rd !== dword(1000 + k, w)) begin errors = errors + 1; if (w == 0) $display("FAIL: C4 lba %0d", 1000 + k); end
   end
   wait_ready(s);
   check(s == 8'h40, "status after C4");
   cpu_rd(3, rd); check(rd[7:0] == 8'hED, "LBA put_lba low (1005)");

   // ---- WRITE (LBA) 50, 2 sectors
   cpu_wr(6, 8'hE0);
   cpu_wr(2, 8'd2);
   cpu_wr(3, 8'd50);
   cpu_wr(4, 8'd0);
   cpu_wr(5, 8'd0);
   cpu_wr(7, 8'h30);
   write_sectors(2, 8'h11);
   wait_ready(s);
   check(s == 8'h50, "status after write");
   t = 0;
   for (k = 0; k < 2; k = k + 1) for (w = 0; w < 256; w = w + 1)
      if (dword(50 + k, w) !== wpat(k, w, 8'h11)) t = t + 1;
   check(t == 0, "written data on disk");
   check(dword(52, 0) == {disk[52*512+1], disk[52*512]} && disk[52*512] == ((52*512*7 + 52*13) & 255), "lba 52 untouched");

   // ---- WRITE MULTIPLE (LBA) 7000, 5 sectors (blocks 4 + 1), then read back
   cpu_wr(6, 8'hE0);
   cpu_wr(2, 8'd5);
   cpu_wr(3, 8'h58);                  // 7000 = 0x1B58
   cpu_wr(4, 8'h1B);
   cpu_wr(5, 8'h00);
   cpu_wr(7, 8'hC5);
   wait_ready(s);
   check(s[3], "C5 block 1 DRQ");
   for (k = 0; k < 4; k = k + 1) for (w = 0; w < 256; w = w + 1) cpu_wr16(wpat(k, w, 8'h40));
   wait_ready(s);
   check(s[3], "C5 block 2 DRQ");
   for (w = 0; w < 256; w = w + 1) cpu_wr16(wpat(4, w, 8'h40));
   wait_ready(s);
   check(s == 8'h50, "status after C5");
   t = 0;
   for (k = 0; k < 5; k = k + 1) for (w = 0; w < 256; w = w + 1)
      if (dword(7000 + k, w) !== wpat(k, w, 8'h40)) t = t + 1;
   check(t == 0, "C5 data on disk");

   cpu_wr(6, 8'hE0);
   cpu_wr(2, 8'd1);
   cpu_wr(3, 8'h5C);                  // 7004
   cpu_wr(4, 8'h1B);
   cpu_wr(5, 8'h00);
   cpu_wr(7, 8'h20);
   read_sectors(7004, 1);
   wait_ready(s);

   // ---- read beyond the end -> error
   cpu_wr(6, 8'hE0);
   cpu_wr(2, 8'd1);
   cpu_wr(3, 8'h00);
   cpu_wr(4, 8'h20);                  // 8192
   cpu_wr(5, 8'h00);
   cpu_wr(7, 8'h20);
   wait_ready(s);
   check(s[0], "out of range read: ERR");
   cpu_rd(1, rd); check(rd[7:0] == 8'h04, "out of range read: ABRT");

   // ---- slave not present: ide.v returns 0xFF (status floats) - command fails
   cpu_wr(6, 8'hB0);
   cpu_wr(7, 8'hEC);
   wait_ready(s);
   check(s[0], "absent slave: ERR");
   cpu_wr(6, 8'hA0);

   // ---- unknown command -> abort
   cpu_wr(7, 8'hF8);
   wait_ready(s);
   check(s[0], "unknown command: ERR");

   // ---- seek -> ok
   cpu_wr(7, 8'h70);
   wait_ready(s);
   check(s == 8'h50, "seek ok");

   $display("firmware requests: %0d (reads %0d, writes %0d)", fw_reqs, fw_rd, fw_wr);
   check(fw_rd == 3 + 6 + 1 && fw_wr == 2 + 5, "request count");
   if (errors == 0) $display("PASS");
   else             $display("FAILED with %0d errors", errors);
   $finish;
end

initial begin
   #200000000;
   $display("FAIL: global timeout");
   $finish;
end

endmodule
