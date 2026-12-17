`timescale 1ns/1ps
// End-to-end disk test: the real Archie (Amber CPU, MEMC, IOC, FDC 1772, IDE podule)
// runs prog.mem (ADFS/IDEFS-style register accesses). The floppy goes through the real
// archie_sd_bridge, the hard disk through the real archie_hdd; the QNICE firmware is
// modelled in both cases. Results are read back from the CPU's RAM.
module tb;
reg clk_sys=0, clk_vid=0, qclk=0;
always #11.9 clk_sys=~clk_sys; always #5.2 clk_vid=~clk_vid; always #10 qclk=~qclk;
reg reset=1, loading=0, rom_wr=0; reg [20:0] rom_addr=0; reg [7:0] rom_data=0; wire rom_busy;
wire wr, rd; wire [19:0] addr; wire [31:0] wdata; wire [3:0] be; wire [7:0] bc;
reg [31:0] rdata; reg rvalid=0; reg wait_r=0;
reg [31:0] mem [0:1048575];
reg [7:0] prog [0:4095];
integer plen;

// ---------------------------------------------------------------- disks
function [7:0] fbyte(input integer n);  fbyte = (n*7 + (n>>8)) & 8'hFF; endfunction       // floppy image
function [7:0] hbyte(input integer lba, input integer b); hbyte = (lba*13 + b*5 + 1) & 8'hFF; endfunction

reg  [1:0] img_mounted = 0;  reg [31:0] img_size = 0;
reg  [1:0] hd_mounted  = 0;  reg [31:0] hd_size  = 0;
wire [31:0] sd_lba; wire [1:0] sd_rd, sd_wr; wire sd_ack; wire [7:0] sd_baddr; wire [15:0] sd_bdout, sd_bdin; wire sd_bwr;
wire [2:0] ide_req; wire [4:0] ide_addr; wire ide_w, ide_r; wire [15:0] ide_wd, ide_rd;

archie_main #(.ROM_QUIET_BITS(6),.ERASE_FIRST(19'h1FFF8),.ERASE_LAST(19'h20007)) dut(
 .clk_sys(clk_sys),.clk_vid(clk_vid),.reset_i(reset),.rom_loading_i(loading),.rom_wr_i(rom_wr),.rom_addr_i(rom_addr),.rom_data_i(rom_data),.rom_busy_o(rom_busy),
 .avm_write_o(wr),.avm_read_o(rd),.avm_address_o(addr),.avm_writedata_o(wdata),.avm_byteenable_o(be),.avm_burstcount_o(bc),.avm_readdata_i(rdata),.avm_readdatavalid_i(rvalid),.avm_waitrequest_i(wait_r),
 .joy0_n_i(5'h1f),.joy1_n_i(5'h1f),.key_num_i(7'd127),.key_pressed_n_i(1'b1),.mouse_x_i(8'd0),.mouse_y_i(8'd0),
 .img_mounted_i(img_mounted),.img_size_i(img_size),.img_wp_i(1'b0),.sd_lba_o(sd_lba),.sd_rd_o(sd_rd),.sd_wr_o(sd_wr),.sd_ack_i(sd_ack),
 .sd_buff_addr_i(sd_baddr),.sd_buff_dout_i(sd_bdout),.sd_buff_din_o(sd_bdin),.sd_buff_wr_i(sd_bwr),
 .ide_req_o(ide_req),.ide_address_i(ide_addr),.ide_write_i(ide_w),.ide_writedata_i(ide_wd),.ide_read_i(ide_r),.ide_readdata_o(ide_rd));

// ---- floppy: real bridge + vdrives/firmware model
wire [31:0] vd_lba; wire [1:0] vd_rd, vd_wr; reg [1:0] vd_ack=0; reg [13:0] vd_addr=0; reg [7:0] vd_dout=0; reg vd_wr_s=0; wire [7:0] vd_din;
archie_sd_bridge br(.clk_sys(clk_sys),.rst_sys(reset),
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

// ---- hard disk: real archie_hdd + firmware model
reg q_ce=0, q_we=0; reg [11:0] q_addr=0; reg [15:0] q_wdata=0; wire [15:0] q_rdata;
archie_hdd hdd(.clk_sys(clk_sys),.rst_sys(1'b0),.img_mounted_i(hd_mounted),.img_size_i(hd_size),
 .ide_req_i(ide_req),.ide_address_o(ide_addr),.ide_write_o(ide_w),.ide_writedata_o(ide_wd),.ide_read_o(ide_r),.ide_readdata_i(ide_rd),.busy_o(),
 .clk_q(qclk),.q_ce_i(q_ce),.q_we_i(q_we),.q_addr_i(q_addr),.q_data_i(q_wdata),.q_data_o(q_rdata));
task q_write(input [11:0] a, input [15:0] d); begin @(posedge qclk); q_addr<=a; q_wdata<=d; q_ce<=1; q_we<=1; @(posedge qclk); q_ce<=0; q_we<=0; end endtask
task q_read(input [11:0] a, output [15:0] d); begin @(posedge qclk); q_addr<=a; q_ce<=1; q_we<=0; @(posedge qclk); #1 d=q_rdata; q_ce<=0; end endtask
integer hd_req=0, b, lba; reg [15:0] st, lo, hi;
initial begin
   #5000;
   forever begin
      q_read(12'h200, st);
      if (st[0]) begin
         q_read(12'h201, lo); q_read(12'h202, hi); lba = {hi, lo}; hd_req = hd_req + 1;
         $display("%t hard disk request lba %0d st=%h", $time, lba, st);
         for (b = 0; b < 512; b = b + 1) q_write(b[11:0], {8'h00, hbyte(lba, b)});
         q_write(12'h203, 16'h0001);
      end
   end
end

// ---------------------------------------------------------------- memory (avalon, ~10 cycles latency)
integer pend=0, lat=0; reg [19:0] raddr;
always @(posedge clk_sys) begin
  rvalid<=0;
  if (wr & ~wait_r) begin
     if(be[0]) mem[addr][7:0]<=wdata[7:0]; if(be[1]) mem[addr][15:8]<=wdata[15:8]; if(be[2]) mem[addr][23:16]<=wdata[23:16]; if(be[3]) mem[addr][31:24]<=wdata[31:24]; end
  if (rd & ~wait_r) begin pend=bc; raddr=addr; lat=10; end
  else if (pend>0) begin if(lat>0) lat=lat-1; else begin rdata<=mem[raddr]; rvalid<=1; raddr=raddr+1; pend=pend-1; end end
end


// IO access trace (first 60)
integer niot = 0;
wire [31:0] c_adr = dut.ARCHIMEDES.cpu_address;
always @(posedge clk_sys)
  if (dut.ARCHIMEDES.cpu_ack && dut.ARCHIMEDES.cpu_stb && c_adr[25:22] == 4'b1100 && c_adr[19:16] != 4'h4 && niot < 200) begin
    niot = niot + 1;
    $display("%t IO %s %h data %h", $time, dut.ARCHIMEDES.cpu_we ? "W" : "R", c_adr, dut.ARCHIMEDES.cpu_we ? dut.ARCHIMEDES.cpu_dat_o : dut.ARCHIMEDES.cpu_dat_i);
  end


// bus trace for a short window
integer nb = 0;
always @(posedge clk_sys)
  if (phase == 99 && nb < 80 && dut.ARCHIMEDES.cpu_stb && dut.ARCHIMEDES.cpu_ack) begin
    nb = nb + 1;
    $display("%t BUS %s %h", $time, dut.ARCHIMEDES.cpu_we ? "W" : "R", c_adr);
  end
integer nv = 0;
always @(posedge clk_sys)
  if (phase == 99 && nv < 30 && dut.avm_read_o && !dut.avm_waitrequest_i) begin
    nv = nv + 1;
    $display("%t AVM read %h burst %0d", $time, dut.avm_address_o, dut.avm_burstcount_o);
  end

// ---------------------------------------------------------------- test
function [31:0] R(input integer byteoff); R = dut.lowram[byteoff/4]; endfunction
integer i, errs=0, phase=0, last_phase=-1;
task check(input integer ok, input [8*60-1:0] msg); begin if (!ok) begin errs=errs+1; $display("FAIL: %0s", msg); end end endtask
initial begin
  for(i=0;i<1048576;i=i+1) mem[i]=32'hDEADBEEF;
  for(i=0;i<4096;i=i+1) prog[i]=8'h00;
  $readmemh("prog.mem", prog);
  plen = 0; for(i=0;i<4096;i=i+1) if (prog[i] !== 8'h00) plen = i+1;
  #500 loading=1; reset=0;
  for(i=0;i<plen+4;i=i+1) begin @(posedge clk_sys); while(rom_busy) @(posedge clk_sys); rom_wr<=1; rom_addr<=i; rom_data<=prog[i]; @(posedge clk_sys); rom_wr<=0; @(posedge clk_sys); end
  repeat(20) @(posedge clk_sys);
  loading=0;
  // mount: floppy 0 = 800K, hard disk 0 = 4 MB (2 cylinders of 16 x 256)
  repeat(100) @(posedge clk_sys);
  img_size = 819200; img_mounted = 2'b01; repeat(10) @(posedge clk_sys); img_mounted = 0;
  hd_size = 4*1024*1024; hd_mounted = 2'b01; repeat(10) @(posedge clk_sys); hd_mounted = 0;
end

always @(posedge clk_sys) begin
  phase = dut.lowram[32'h3F00/4];
  if (phase != last_phase) begin $display("%t phase %0d", $time, phase); last_phase = phase; end
end

integer t;
initial begin
  t = 0;
  while (phase != 5 && t < 4000) begin #1000000; t = t + 1; end    // up to 4 s
  $display("---- results (phase %0d)", phase);
  $display("IDE: status after reset %h (polls %0d), drive select readback %h", R(0)&255, R(4), R(8)&255);
  $display("IDE: IDENTIFY status %h, word0 %h, word1 %h, after %h, words %0d", R(12)&255, R(16)&16'hFFFF, R(20)&16'hFFFF, R(24)&255, R(28));
  $display("IDE: READ status %h, data %h %h %h, after %h", R(32)&255, R(256)&16'hFFFF, R(260)&16'hFFFF, R(256+255*4)&16'hFFFF, R(36)&255);
  $display("FDC: %0d bytes, last status %h, polls %0d, first bytes %h", R(48), R(52)&255, R(56), R(2048));
  $display("requests: floppy %0d, hard disk %0d", fd_req, hd_req);
  check(phase == 5, "program did not finish");
  check((R(0)&8'hC9) == 8'h40, "IDE status after reset");
  check((R(8)&255) == 8'hA0, "IDE drive select readback");
  check((R(12)&255) == 8'h58, "IDENTIFY status");
  check((R(16)&16'hFFFF) == 16'h0040 && (R(20)&16'hFFFF) == 16'd2, "IDENTIFY data");
  check(R(28) == 256, "IDENTIFY word count");
  check((R(32)&255) == 8'h58, "READ status");
  for (i = 0; i < 256; i = i + 1)
     if ((R(256+4*i)&16'hFFFF) != {hbyte(0,2*i+1), hbyte(0,2*i)}) begin if (errs < 20) $display("READ word %0d = %h", i, R(256+4*i)&16'hFFFF); errs = errs + 1; end
  check(R(48) == 1024, "FDC byte count");
  for (i = 0; i < 1024; i = i + 1)
     if (((R(2048 + (i & ~3)) >> (8*(i&3))) & 255) != fbyte(1024+i)) begin if (errs < 30) $display("FDC byte %0d = %h want %h", i, (R(2048 + (i & ~3)) >> (8*(i&3))) & 255, fbyte(1024+i)); errs = errs + 1; end
  if (errs == 0) $display("DISKS TEST PASS"); else $display("DISKS TEST FAIL (%0d)", errs);
  $finish;
end
endmodule
