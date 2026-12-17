// Archimedes CMOS RAM (256 bytes behind the PCF8583 I2C model) with a QNICE port, so
// that the firmware can load it from and save it to /archie/archiecmos on the SD card.
//
// Archie side (clk_sys): the EEPROM_24C0x model's RAM interface, 1 clock read latency.
//
// QNICE device (one 4K window, see globals.vhd C_DEV_ARCHIE_CMOS):
//   0x000..0x0FF  read : CMOS byte n
//                 write: CMOS byte n (carried into clk_sys; poll 0x100 bit 0 before the next)
//   0x100         read : bit 0 = a QNICE write is still on its way
//                        bit 1 = save request: RISC OS changed the CMOS and has left it alone
//                                for about 0.8 s since
//                        bit 2 = changed since the last clear
//   0x101         write: clear "changed" (do this before reading the bytes to save them)
//   0x102         read : 0xC305 (lets the firmware see that the device exists)
//
// The RAM has one write port (clk_sys) and two read ports: a registered one for the
// EEPROM model and an asynchronous one for QNICE (distributed RAM). QNICE writes are
// handed over to clk_sys with a toggle handshake.

`timescale 1 ps / 1 ps

module archie_cmos
#(
   parameter QUIET_BITS = 25          // 2^25 clocks at 42 MHz = 0.8 s
)
(
   input             clk_sys,
   input       [7:0] addr_i,
   input       [7:0] din_i,
   input             we_i,
   output reg  [7:0] dout_o,

   input             clk_q,
   input             q_ce_i,
   input             q_we_i,
   input      [11:0] q_addr_i,
   input      [15:0] q_data_i,
   output reg [15:0] q_data_o
);

(* ram_style = "distributed" *) reg [7:0] mem [0:255];
initial $readmemh("archie_cmos.mem", mem);

// ---------------------------------------------------------------- QNICE -> clk_sys writes
reg       q_tgl = 1'b0;            // clk_q: toggled per write
reg [7:0] q_wa  = 8'd0;
reg [7:0] q_wd  = 8'd0;
reg       q_clr_tgl = 1'b0;        // clk_q: toggled per "clear changed"
reg [2:0] s_ack_sync = 3'b000;     // clk_sys write done, back in clk_q

reg [2:0] s_tgl_sync = 3'b000;     // clk_q toggle in clk_sys
reg [2:0] s_clr_sync = 3'b000;
reg       s_done_tgl = 1'b0;       // clk_sys: write done

wire q_busy = (s_ack_sync[2] != q_tgl);

always @(posedge clk_q) begin
   s_ack_sync <= {s_ack_sync[1:0], s_done_tgl};
   if (q_ce_i & q_we_i) begin
      if (q_addr_i[11:8] == 4'h0 && !q_busy) begin
         q_wa  <= q_addr_i[7:0];
         q_wd  <= q_data_i[7:0];
         q_tgl <= ~q_tgl;
      end
      if (q_addr_i == 12'h101) q_clr_tgl <= ~q_clr_tgl;
   end
end

// ---------------------------------------------------------------- clk_sys
reg                  changed = 1'b0;
reg [QUIET_BITS-1:0] quiet   = 0;
wire                 quiet_full = &quiet;

always @(posedge clk_sys) begin
   s_tgl_sync <= {s_tgl_sync[1:0], q_tgl};
   s_clr_sync <= {s_clr_sync[1:0], q_clr_tgl};

   if (we_i)
      mem[addr_i] <= din_i;
   else if (s_tgl_sync[2] != s_done_tgl) begin
      mem[q_wa]  <= q_wd;            // q_wa/q_wd are stable while the toggle is pending
      s_done_tgl <= ~s_done_tgl;
   end
   dout_o <= mem[addr_i];

   // RISC OS writes that really change a setting win over a clear in the same clock.
   // The clock registers (physical 0x00..0x0F) are not settings: leave them out.
   if (we_i && addr_i[7:4] != 4'h0 && mem[addr_i] != din_i) begin
      changed <= 1'b1;
      quiet   <= 0;
   end else begin
      if (s_clr_sync[2] != s_clr_sync[1]) changed <= 1'b0;
      if (!quiet_full) quiet <= quiet + 1'd1;
   end
end

// ---------------------------------------------------------------- status into clk_q
reg [1:0] q_changed_sync = 2'b00;
reg [1:0] q_save_sync    = 2'b00;
always @(posedge clk_q) begin
   q_changed_sync <= {q_changed_sync[0], changed};
   q_save_sync    <= {q_save_sync[0], changed & quiet_full};
end

always @(*) begin
   case (q_addr_i)
      12'h100: q_data_o = {13'd0, q_changed_sync[1], q_save_sync[1], q_busy};
      12'h102: q_data_o = 16'hC305;
      default: q_data_o = (q_addr_i[11:8] == 4'h0) ? {8'h00, mem[q_addr_i[7:0]]} : 16'h0000;
   endcase
end

endmodule
