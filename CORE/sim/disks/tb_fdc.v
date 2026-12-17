`timescale 1ns/1ps
// Fast floppy test without the CPU: fdc1772 (Archie setup) + real archie_sd_bridge
// + a vdrives/firmware model. Reads track 0 / side 0 / sector 1 (1K) like ADFS.
module tb;
reg clk=0, qclk=0; always #11.9 clk=~clk; always #10 qclk=~qclk;
reg reset=1;
function [7:0] fbyte(input integer n); fbyte = (n*7 + (n>>8)) & 8'hFF; endfunction

reg [2:0] c7=0; reg en7=0;
always @(posedge clk) en7 <= 1;   // 6x fast drive: the test only cares about the data path

reg [1:0] img_mounted=0; reg [31:0] img_size=0;
reg sel=0, rw=1; reg [1:0] a=0; reg [7:0] din=0; wire [7:0] dout; wire irq, drq;
wire [31:0] sd_lba; wire [1:0] sd_rd, sd_wr; wire sd_ack; wire [7:0] sd_baddr; wire [15:0] sd_bdout, sd_bdin; wire sd_bwr;
reg [1:0] drive=2'b11; reg side=1, motor=0, frst=0;

fdc1772 #(.EXT_MOTOR(1'b1), .CLK_EN(16'd7000)) fdc(
 .clkcpu(clk),.clk8m_en(en7),.cpu_sel(sel),.cpu_rw(rw),.cpu_addr(a),.cpu_dout(dout),.cpu_din(din),.irq(irq),.drq(drq),
 .img_mounted(img_mounted),.img_size(img_size),.img_wp(2'b00),.img_ds(1'b0),.sd_lba(sd_lba),.sd_rd(sd_rd),.sd_wr(sd_wr),.sd_ack(sd_ack),
 .sd_buff_addr(sd_baddr),.sd_dout(sd_bdout),.sd_din(sd_bdin),.sd_dout_strobe(sd_bwr),
 .floppy_drive(drive),.floppy_motor(motor),.floppy_side(side),.floppy_reset(frst),.floppy_step(),.floppy_ready());

wire [31:0] vd_lba; wire [1:0] vd_rd, vd_wr; reg [1:0] vd_ack=0; reg [13:0] vd_addr=0; reg [7:0] vd_dout=0; reg vd_wr_s=0; wire [7:0] vd_din;
archie_sd_bridge br(.clk_sys(clk),.rst_sys(reset),
 .fdc_lba_i(sd_lba),.fdc_rd_i(sd_rd),.fdc_wr_i(sd_wr),.fdc_ack_o(sd_ack),.fdc_buff_addr_o(sd_baddr),.fdc_buff_dout_o(sd_bdout),.fdc_buff_wr_o(sd_bwr),.fdc_buff_din_i(sd_bdin),
 .clk_q(qclk),.rst_q(reset),.vd_lba_o(vd_lba),.vd_rd_o(vd_rd),.vd_wr_o(vd_wr),.vd_ack_i(vd_ack),
 .vd_buff_addr_i(vd_addr),.vd_buff_dout_i(vd_dout),.vd_buff_wr_i(vd_wr_s),.vd_buff_din_o(vd_din));
integer fd_req=0, n, base;
always @(posedge qclk) begin
   if (|vd_rd || |vd_wr) begin : serve
      reg [1:0] d; d = |vd_rd ? vd_rd : vd_wr;
      fd_req = fd_req + 1; base = vd_lba * 512;
      $display("%t floppy request lba %0d rd=%b wr=%b", $time, vd_lba, vd_rd, vd_wr);
      repeat (3) @(posedge qclk); vd_ack <= d; repeat (3) @(posedge qclk);
      for (n = 0; n < 512; n = n + 1) begin
         vd_addr <= n;
         if (|vd_rd) begin vd_dout <= fbyte(base+n); @(posedge qclk); vd_wr_s <= 1; @(posedge qclk); vd_wr_s <= 0; end
         else repeat (3) @(posedge qclk);
      end
      @(posedge qclk); vd_ack <= 0; repeat (3) @(posedge qclk);
   end
end

// CPU bus: one access = sel for 8 clocks (like an IOC slow cycle)
task wr(input [1:0] ad, input [7:0] d); begin @(posedge clk); a<=ad; din<=d; rw<=0; sel<=1; repeat(8) @(posedge clk); sel<=0; rw<=1; repeat(4) @(posedge clk); end endtask
task rd(input [1:0] ad, output [7:0] d); begin @(posedge clk); a<=ad; rw<=1; sel<=1; repeat(8) @(posedge clk); d=dout; sel<=0; repeat(4) @(posedge clk); end endtask

// FPGA power-up values of output regs zinit.py does not see
initial begin fdc.sd_rd = 0; fdc.sd_wr = 0; fdc.sd_lba = 0; end
integer cnt=0, errs=0, polls=0; reg [7:0] st, b; reg [7:0] buf_ [0:1023];
initial begin
  repeat(20) @(posedge clk); reset=0;
  repeat(100) @(posedge clk);
  img_size=819200; img_mounted=2'b01; repeat(10) @(posedge clk); img_mounted=0;
  repeat(100) @(posedge clk);
  frst=0; repeat(50) @(posedge clk); frst=1;            // latch B reset pulse
  drive=2'b10; side=1; motor=1;                          // drive 0, side 0, motor on
  repeat(100) @(posedge clk);
  rd(0, st); $display("%t status before %h", $time, st);
  wr(1, 0); wr(2, 1); wr(0, 8'h80);                       // track 0, sector 1, READ SECTOR
  repeat(50) @(posedge clk);
  while (1) begin
     rd(0, st); polls=polls+1;
     if (st[1]) begin rd(3, b); if (cnt<1024) buf_[cnt]=b; cnt=cnt+1; end
     else if (!st[0]) begin
        $display("%t done: status %h after %0d bytes, %0d polls, %0d sd requests", $time, st, cnt, polls, fd_req);
        for (n=0;n<1024 && n<cnt;n=n+1) if (buf_[n] != fbyte(1024+n)) begin if (errs<10) $display("byte %0d = %h want %h", n, buf_[n], fbyte(1024+n)); errs=errs+1; end
        if (cnt==1024 && errs==0 && st==8'h80) $display("FDC TEST PASS"); else $display("FDC TEST FAIL");
        $finish;
     end
     if (polls % 50000 == 0) $display("%t poll %0d status %h bytes %0d", $time, polls, st, cnt);
  end
end
initial begin #3000000000; $display("TIMEOUT"); $finish; end

// debug monitor
integer nidx=0; reg li=0;
always @(posedge clk) begin
  if (fdc.fd_index & ~li) nidx = nidx + 1; li <= fdc.fd_index;
end
always @(fdc.motor_spin_up_done or fdc.fd_ready or fdc.fd_present or fdc.sd_rd or fdc.motor_on or fdc.fd_track or fdc.sd_ack)
  $display("%t MON spinup_done=%b ready=%b present=%b motor_on=%b sd_rd=%b ack=%b fd_track=%0d idx=%0d", $time,
     fdc.motor_spin_up_done, fdc.fd_ready, fdc.fd_present, fdc.motor_on, fdc.sd_rd, fdc.sd_ack, fdc.fd_track, nidx);
always #10000000 $display("%t RATE %0d sel=%b motor=%b suc=%0d", $time, fdc.fdd[0].floppy.rate, fdc.fdd[0].floppy.select, fdc.fdd[0].floppy.motor_on, fdc.fdd[0].floppy.spin_up_counter);
endmodule
