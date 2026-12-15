`timescale 1ns/1ps
// RISC OS restarts the handshake (HRST) while replies are still queued:
// the keyboard must answer the new HRST with FF and nothing stale before it.
module tb;
reg clk=0; always #11.9 clk=~clk;
reg rst=1, st=0; reg [7:0] d=0; wire [7:0] kd; wire ks; wire rdy;
archie_kbd u(.clk(clk),.reset(rst),.host_data(d),.host_strobe(st),.kbd_data(kd),.kbd_strobe(ks),.kbd_ready_o(rdy),
  .key_num_i(7'd127),.key_pressed_n_i(1'b1),.mouse_x_i(8'd100),.mouse_y_i(8'd100),
  .mouse_left_n_i(1'b1),.mouse_middle_n_i(1'b1),.mouse_right_n_i(1'b1),.joy_left_n_i(1'b1),.joy_right_n_i(1'b1));
reg [7:0] got [0:15]; integer n=0; always @(posedge clk) if (ks) begin got[n]=kd; n=n+1; $display("  keyboard -> host %h", kd); end
task sendq(input [7:0] b); begin d=b; st=1; repeat(500) @(posedge clk); st=0; repeat(50) @(posedge clk); end endtask
initial begin repeat(10) @(posedge clk); rst=0;
  sendq(8'hFF); sendq(8'h20); sendq(8'h20);        // HRST, RQID, RQID queued quickly
  sendq(8'hFF);                                    // HRST again before they went out
  repeat(40000) @(posedge clk);
  sendq(8'hFE); repeat(20000) @(posedge clk); sendq(8'hFD); repeat(20000) @(posedge clk);
  if (got[n-3]==8'hFF && got[n-2]==8'hFE && got[n-1]==8'hFD && rdy) $display("PASS: clean FF FE FD after the restart, handshake complete");
  else $display("FAIL");
  $finish; end
endmodule
