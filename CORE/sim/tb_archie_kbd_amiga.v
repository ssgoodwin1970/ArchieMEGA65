`timescale 1ns/1ps
// Amiga mouse: quadrature on port 1 directions. Mouse resting with H low
// (looks like a held 1351 middle button), then moves right 8 steps and up 4.
// Expect: no Menu (71) key packets, mouse dx about 8 (the first edges before detection are lost) and dy 4.
module tb;
reg clk=0; always #11.9 clk=~clk;
reg rst=1, st=0; reg [7:0] d=0; wire [7:0] kd; wire ks;
reg [6:0] knum=0;
reg H=0, HQ=1, V=1, VQ=1;   // resting with H low
always @(posedge clk) knum <= (knum==79) ? 0 : knum+1;
archie_kbd #(.CLK_HZ(42000000)) u(.clk(clk),.reset(rst),.host_data(d),.host_strobe(st),.kbd_data(kd),.kbd_strobe(ks),.kbd_ready_o(),
  .key_num_i(knum),.key_pressed_n_i(1'b1),.mouse_x_i(8'hFF),.mouse_y_i(8'hFF),.mouse_left_n_i(1'b1),
  .mouse_middle_n_i(H),.mouse_right_n_i(V),.joy_left_n_i(VQ),.joy_right_n_i(HQ));
reg got=0; integer menu=0, n=0; reg [7:0] b [0:63];
reg host_ack=0;   // after the handshake, the host acks every byte (3F after the 1st, 33 after the 2nd)
always @(posedge clk) if (ks) begin $display("  keyboard -> host %h", kd); got=1;
  if (host_ack) begin b[n]=kd; n=n+1; if (kd==8'hC7||kd==8'hD7) menu=menu+1; end end
always @(posedge clk) if (host_ack && ks) fork begin repeat(100) @(posedge clk); d <= (n[0]) ? 8'h3F : 8'h33; st<=1; repeat(500) @(posedge clk); st<=0; end join_none
task send(input [7:0] x); begin d=x; st=1; repeat(500) @(posedge clk); st=0; end endtask
task waitbyte; begin got=0; while(!got) @(posedge clk); repeat(100) @(posedge clk); end endtask
task xstep; begin {H,HQ} = ({H,HQ}==2'b00)?2'b01:({H,HQ}==2'b01)?2'b11:({H,HQ}==2'b11)?2'b10:2'b00; repeat(8400) @(posedge clk); end endtask
task ystep; begin {V,VQ} = ({V,VQ}==2'b11)?2'b01:({V,VQ}==2'b01)?2'b00:({V,VQ}==2'b00)?2'b10:2'b11; repeat(8400) @(posedge clk); end endtask
integer i, sx=0, sy=0;
initial begin repeat(10) @(posedge clk); rst=0;
  send(8'hFF); waitbyte; send(8'hFE); waitbyte; send(8'hFD); waitbyte;
  send(8'h33); host_ack=1; repeat(50000) @(posedge clk);
  for (i=0;i<8;i=i+1) xstep;
  for (i=0;i<4;i=i+1) ystep;
  repeat(2000000) @(posedge clk);
  for (i=0;i+1<n;i=i+2) if (b[i] < 8'h80) begin sx=sx+$signed(b[i][6:0]<<1)/2; sy=sy+$signed(b[i+1][6:0]<<1)/2; end
  $display("amiga=%0d  menu packets=%0d  total dx=%0d dy=%0d", u.amiga, menu, sx, sy);
  if (u.amiga && menu==0 && (sx>=6||sx<=-6) && (sy==4||sy==-4)) $display("AMIGA TEST PASS"); else $display("AMIGA TEST FAIL");
  $finish; end
endmodule
