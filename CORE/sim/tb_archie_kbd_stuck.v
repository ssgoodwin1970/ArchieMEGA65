`timescale 1ns/1ps
// a mouse line stuck "pressed" from reset must never produce an event
module tb;
reg clk=0; always #11.9 clk=~clk;
reg rst=1, st=0; reg [7:0] d=0; wire [7:0] kd; wire ks; reg [6:0] knum=0;
always @(posedge clk) knum <= (knum==79) ? 0 : knum+1;
archie_kbd u(.clk(clk),.reset(rst),.host_data(d),.host_strobe(st),.kbd_data(kd),.kbd_strobe(ks),.kbd_ready_o(),
  .key_num_i(knum),.key_pressed_n_i(1'b1),.mouse_x_i(8'd100),.mouse_y_i(8'd100),
  .mouse_left_n_i(1'b1),.mouse_middle_n_i(1'b0),.mouse_right_n_i(1'b1),.joy_left_n_i(1'b1),.joy_right_n_i(1'b1));
integer n=0; always @(posedge clk) if (ks) begin n=n+1; $display("  keyboard -> host %h", kd); end
task send(input [7:0] b); begin d=b; st=1; repeat(500) @(posedge clk); st=0; repeat(20000) @(posedge clk); end endtask
initial begin repeat(10) @(posedge clk); rst=0;
  send(8'hFF); send(8'hFE); send(8'hFD); send(8'h33); repeat(100000) @(posedge clk);
  if (n==3) $display("PASS: only the 3 handshake replies, stuck middle button ignored"); else $display("FAIL: %0d bytes", n);
  $finish; end
endmodule
