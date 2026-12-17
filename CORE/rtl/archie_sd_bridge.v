// Floppy "SD" bridge: Archie fdc1772 (clk_sys) <-> M2M vdrives.vhd (QNICE clock)
//
// On the MiSTer, hps_io gives the fdc1772 a 16-bit "WIDE" SD buffer interface in
// the core clock domain. M2M's vdrives.vhd is 8 bits wide and runs in the QNICE
// clock domain. This bridge copies one 512-byte block at a time through a small
// dual-clock transfer RAM:
//
//   read : fdc raises sd_rd -> QNICE fills the transfer RAM (vdrives sd_rd/ack)
//          -> bridge copies 256 words into the fdc buffer while sd_ack is high
//   write: fdc raises sd_wr -> bridge copies 256 words out of the fdc buffer
//          while sd_ack is high -> QNICE writes the block (vdrives sd_wr/ack)
//
// fdc1772 drops sd_rd/sd_wr when it sees sd_ack and moves on when sd_ack falls,
// so it never sees the QNICE side directly. Byte order is little-endian, as with
// MiSTer's WIDE mode: word k = {byte 2k+1, byte 2k}.

`timescale 1 ps / 1 ps

module archie_sd_bridge
(
   // fdc1772 side (clk_sys)
   input             clk_sys,
   input             rst_sys,
   input      [31:0] fdc_lba_i,
   input       [1:0] fdc_rd_i,
   input       [1:0] fdc_wr_i,
   output reg        fdc_ack_o,
   output reg  [7:0] fdc_buff_addr_o,
   output reg [15:0] fdc_buff_dout_o,
   output reg        fdc_buff_wr_o,
   input      [15:0] fdc_buff_din_i,

   // vdrives side (QNICE clock)
   input             clk_q,
   input             rst_q,
   output reg [31:0] vd_lba_o,
   output reg  [1:0] vd_rd_o,
   output reg  [1:0] vd_wr_o,
   input       [1:0] vd_ack_i,
   input      [13:0] vd_buff_addr_i,
   input       [7:0] vd_buff_dout_i,
   input             vd_buff_wr_i,
   output      [7:0] vd_buff_din_o,

   output            waitq_o            // clk_sys: a block request is waiting for the QNICE firmware
);

///////////////////////////////////////////////////////////////////////////////
// Transfer RAM: 256 x 16 bit, two byte lanes, port M (clk_sys, word) and
// port Q (clk_q, byte)
///////////////////////////////////////////////////////////////////////////////

reg  [7:0] ram_lo [0:255];
reg  [7:0] ram_hi [0:255];

reg  [7:0] m_addr;
reg        m_we;
reg [15:0] m_wdata;
reg [15:0] m_q;

always @(posedge clk_sys) begin
   if (m_we) begin
      ram_lo[m_addr] <= m_wdata[7:0];
      ram_hi[m_addr] <= m_wdata[15:8];
   end
   m_q <= {ram_hi[m_addr], ram_lo[m_addr]};
end

wire       q_we   = vd_buff_wr_i & |vd_ack_i;
wire [7:0] q_word = vd_buff_addr_i[8:1];
reg        q_sel;
reg  [7:0] q_lo, q_hi;

always @(posedge clk_q) begin
   if (q_we & ~vd_buff_addr_i[0]) ram_lo[q_word] <= vd_buff_dout_i;
   if (q_we &  vd_buff_addr_i[0]) ram_hi[q_word] <= vd_buff_dout_i;
   q_lo  <= ram_lo[q_word];
   q_hi  <= ram_hi[q_word];
   q_sel <= vd_buff_addr_i[0];
end

assign vd_buff_din_o = q_sel ? q_hi : q_lo;

///////////////////////////////////////////////////////////////////////////////
// clk_sys side
///////////////////////////////////////////////////////////////////////////////

localparam S_IDLE = 0, S_COPYOUT = 1, S_WAITQ = 2, S_COPYIN = 3, S_GAP = 4;

reg  [2:0] state = S_IDLE;
reg  [8:0] cnt;
reg        req_tgl = 1'b0;          // clk_sys -> clk_q: start a block transfer
reg        req_drv;                 // which drive (stable while a request runs)
reg        req_write;               // 0 = read block, 1 = write block
reg [31:0] req_lba;

reg        done_tgl = 1'b0;         // clk_q: toggled when a block transfer has finished
reg  [2:0] done_sync = 0;           // clk_q -> clk_sys: block transfer finished
always @(posedge clk_sys) done_sync <= {done_sync[1:0], done_tgl};
wire       done = (done_sync[2] == req_tgl);

always @(posedge clk_sys) begin
   m_we          <= 1'b0;
   fdc_buff_wr_o <= 1'b0;

   case (state)
   S_IDLE: begin
      fdc_ack_o <= 1'b0;
      cnt       <= 0;
      if (|fdc_rd_i) begin
         req_drv   <= fdc_rd_i[1];
         req_write <= 1'b0;
         req_lba   <= fdc_lba_i;
         req_tgl   <= ~req_tgl;
         state     <= S_WAITQ;
      end else if (|fdc_wr_i) begin
         req_drv   <= fdc_wr_i[1];
         req_write <= 1'b1;
         req_lba   <= fdc_lba_i;
         fdc_ack_o <= 1'b1;
         state     <= S_COPYOUT;
      end
   end

   // fdc buffer -> transfer RAM: the address register plus the fdc buffer's
   // own read register mean the data for address n arrives when cnt = n + 2
   S_COPYOUT: begin
      fdc_ack_o       <= 1'b1;
      fdc_buff_addr_o <= cnt[7:0];
      if (cnt >= 9'd2) begin
         m_addr  <= cnt[7:0] - 2'd2;
         m_wdata <= fdc_buff_din_i;
         m_we    <= 1'b1;
      end
      cnt <= cnt + 1'd1;
      if (cnt == 9'd257) begin
         fdc_ack_o <= 1'b0;
         req_tgl   <= ~req_tgl;
         state     <= S_WAITQ;
      end
   end

   S_WAITQ: begin
      fdc_ack_o <= 1'b0;
      cnt       <= 0;
      m_addr    <= 0;
      if (done) state <= req_write ? S_GAP : S_COPYIN;
   end

   // transfer RAM -> fdc buffer (transfer RAM has 1 clock read latency)
   S_COPYIN: begin
      fdc_ack_o <= 1'b1;
      m_addr    <= cnt[7:0] + 1'd1;
      if (cnt != 0) begin
         fdc_buff_addr_o <= cnt[7:0] - 1'd1;
         fdc_buff_dout_o <= m_q;
         fdc_buff_wr_o   <= 1'b1;
      end
      cnt <= cnt + 1'd1;
      if (cnt == 9'd256) state <= S_GAP;
   end

   // drop sd_ack; give the fdc a few clocks to see the falling edge and to
   // either raise its next request or go idle
   S_GAP: begin
      fdc_ack_o <= 1'b0;
      cnt       <= cnt + 1'd1;
      if (cnt[2:0] == 3'd7) state <= S_IDLE;
   end
   endcase

   if (rst_sys) begin
      state     <= S_IDLE;
      fdc_ack_o <= 1'b0;
   end
end

assign waitq_o = (state == S_WAITQ);

// S_COPYIN reads the transfer RAM one address ahead: m_q holds word cnt-1
// when cnt is presented. The first read (word 0) is started in S_WAITQ.

///////////////////////////////////////////////////////////////////////////////
// clk_q side: run one vdrives block transfer per request toggle
///////////////////////////////////////////////////////////////////////////////

reg  [2:0] req_sync = 0;
reg  [1:0] qstate   = 0;
reg        q_drv;
always @(posedge clk_q) begin
   req_sync <= {req_sync[1:0], req_tgl};
   case (qstate)
   0: if (req_sync[2] != done_tgl) begin
         q_drv    <= req_drv;
         vd_lba_o <= req_lba;
         vd_rd_o  <= req_write ? 2'b00 : (req_drv ? 2'b10 : 2'b01);
         vd_wr_o  <= req_write ? (req_drv ? 2'b10 : 2'b01) : 2'b00;
         qstate   <= 1;
      end
   1: if (vd_ack_i[q_drv]) begin       // firmware took the request
         vd_rd_o <= 2'b00;
         vd_wr_o <= 2'b00;
         qstate  <= 2;
      end
   2: if (~vd_ack_i[q_drv]) begin      // block transferred
         done_tgl <= ~done_tgl;
         qstate   <= 0;
      end
   default: qstate <= 0;
   endcase

   if (rst_q) begin
      qstate  <= 0;
      vd_rd_o <= 2'b00;
      vd_wr_o <= 2'b00;
   end
end

endmodule
