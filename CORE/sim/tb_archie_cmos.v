// Unit test for rtl/archie_cmos.v. Run from CORE/rtl:
//   iverilog -g2012 -o /tmp/c ../sim/tb_archie_cmos.v archie_cmos.v && vvp -n /tmp/c
`timescale 1 ps / 1 ps
module tb;
reg cs=0, cq=0; always #11905 cs=~cs; always #10000 cq=~cq;
reg [7:0] a=0, d=0; reg we=0; wire [7:0] dout;
reg qce=0, qwe=0; reg [11:0] qa=0; reg [15:0] qd=0; wire [15:0] qo;
archie_cmos #() u(.clk_sys(cs),.addr_i(a),.din_i(d),.we_i(we),.dout_o(dout),
 .clk_q(cq),.q_ce_i(qce),.q_we_i(qwe),.q_addr_i(qa),.q_data_i(qd),.q_data_o(qo));
defparam u.QUIET_BITS = 8;
integer i, err=0;
task qw(input [11:0] ad, input [15:0] v); begin
  @(negedge cq); qa=ad; qd=v; qce=1; qwe=1; @(negedge cq); qce=0; qwe=0;
end endtask
task qbusy; begin qa=12'h100; #1; while (qo[0]) begin @(negedge cq); qa=12'h100; #1; end end endtask
task sw(input [7:0] ad, input [7:0] v); begin @(negedge cs); a=ad; d=v; we=1; @(negedge cs); we=0; end endtask
initial begin
  #100000;
  qa=12'h102; #1; if (qo!==16'hC305) begin err=err+1; $display("id %h",qo); end
  qa=12'h0C5; #1; if (qo!==16'h0081) begin err=err+1; $display("init C5 %h",qo); end
  // load 256 bytes via QNICE
  for (i=0;i<256;i=i+1) begin qbusy; qw(i, 16'hAB00 | (i ^ 8'h5A)); end
  qbusy;
  for (i=0;i<256;i=i+1) begin qa=i; #1; if (qo!==((i^8'h5A)&8'hFF)) begin err=err+1; $display("q rd %0d %h",i,qo); end end
  // archie side sees it
  @(negedge cs); a=8'h33; @(negedge cs); @(negedge cs); if (dout!==(8'h33^8'h5A)) begin err=err+1; $display("sys rd %h",dout); end
  qa=12'h100; #1; if (qo[2:1]!==0) begin err=err+1; $display("changed after load %h",qo); end
  // write to clock register: no change flag
  sw(8'h02, 8'h99); repeat(600) @(posedge cs);
  qa=12'h100; #1; if (qo[2:1]!==0) begin err=err+1; $display("changed after rtc %h",qo); end
  // same value write: no change
  sw(8'h40, 8'h40^8'h5A); repeat(20) @(posedge cs); qa=12'h100; #1; if (qo[2]!==0) begin err=err+1; $display("same val %h",qo); end
  // real change
  sw(8'h40, 8'h11); repeat(20) @(posedge cs); qa=12'h100; #1; if (qo[2:1]!==2'b10) begin err=err+1; $display("chg %h",qo); end
  repeat(300) @(posedge cs); qa=12'h100; #1; if (qo[2:1]!==2'b11) begin err=err+1; $display("save %h",qo); end
  qa=12'h040; #1; if (qo!==16'h11) begin err=err+1; $display("rd40 %h",qo); end
  qw(12'h101,0); repeat(20) @(posedge cq); qa=12'h100; #1; if (qo[2:1]!==0) begin err=err+1; $display("clr %h",qo); end
  if (err==0) $display("CMOS TEST PASS"); else $display("CMOS TEST FAIL %0d",err);
  $finish;
end
endmodule
