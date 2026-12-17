// Archimedes IDE hard disk controller "host" for the MEGA65
//
// On the MiSTer the IDE task file (Archie_MiSTer rtl/ide.v inside podule_ide) is
// serviced by the ARM: Main_MiSTer ide.cpp polls ide.v's `request` output, reads
// and writes the task-file registers through the management port and moves the
// sector data through the management buffer (address 15).
//
// This module does the same job in hardware. It implements the subset of
// ide.cpp's handle_hdd() that matters for a hard disk image (IDENTIFY, READ /
// WRITE (MULTIPLE), SET MULTIPLE, INITIALIZE DEVICE PARAMETERS and the no-data
// commands) and fetches/stores one 512-byte sector at a time from/to the QNICE
// firmware, which reads the .hdf straight from the SD card.
//
// QNICE device (one 4K window, see globals.vhd C_DEV_ARCHIE_HDD):
//   0x000..0x1FF  write: sector data for a read request  (byte n of the sector)
//                 read : sector data of a write request
//   0x200         read : bit 0 = request pending, bit 1 = write, bit 2 = drive
//   0x201/0x202   read : LBA low / high word of the pending request
//   0x203         write: bit 0 = 1: request done, bit 1 = 1: request failed
//   0x204         read : 0xA1DE (lets the firmware see that the device exists)
//
// The two transfer buffers are small LUT RAMs, written in one clock domain and
// read asynchronously in the other one while the handshake keeps them stable.
//
// Sector byte order is little-endian, as on the MiSTer: ATA data word k is
// {byte 2k+1, byte 2k}.

`timescale 1 ps / 1 ps

module archie_hdd
(
   // Archie side (clk_sys)
   input             clk_sys,
   input             rst_sys,

   input       [1:0] img_mounted_i,     // vdrives drive 2 / 3 mount strobes
   input      [31:0] img_size_i,        // image size in bytes (0 = unmounted)

   input       [2:0] ide_req_i,         // ide.v `request`
   output reg  [4:0] ide_address_o,     // management port (podule_ide)
   output reg        ide_write_o,
   output reg [15:0] ide_writedata_o,
   output reg        ide_read_o,
   input      [15:0] ide_readdata_i,

   output            busy_o,            // a sector request is waiting for the QNICE firmware

   // QNICE side (clk_q)
   input             clk_q,
   input             q_ce_i,
   input             q_we_i,
   input      [11:0] q_addr_i,
   input      [15:0] q_data_i,
   output reg [15:0] q_data_o
);

///////////////////////////////////////////////////////////////////////////////
// ATA constants (Main_MiSTer ide.h)
///////////////////////////////////////////////////////////////////////////////

localparam [7:0] ST_BSY = 8'h80, ST_RDY = 8'h40, ST_DSC = 8'h10,
                 ST_DRQ = 8'h08, ST_IRQ = 8'h04, ST_END = 8'h02, ST_ERR = 8'h01;
localparam [7:0] ERR_ABRT = 8'h04;
localparam [5:0] MAX_SPB = 6'd32;      // ide.v buffer: 32 sectors

///////////////////////////////////////////////////////////////////////////////
// Transfer buffers and QNICE handshake
///////////////////////////////////////////////////////////////////////////////

// read path: QNICE writes bytes, clk_sys reads words
reg [7:0] rbuf_lo [0:255];
reg [7:0] rbuf_hi [0:255];
// write path: clk_sys writes words, QNICE reads bytes
reg [7:0] wbuf_lo [0:255];
reg [7:0] wbuf_hi [0:255];

// request registers (clk_sys domain, stable while a request is pending)
reg        req_tgl = 1'b0;
reg [31:0] req_lba;
reg        req_wr;
reg        req_drv;

// QNICE domain
reg  [2:0] q_req_sync = 3'b000;
reg        q_done_tgl = 1'b0;
reg        q_err      = 1'b0;
wire       q_pending  = q_req_sync[2] ^ q_done_tgl;

always @(posedge clk_q) begin
   q_req_sync <= {q_req_sync[1:0], req_tgl};
   if (q_ce_i & q_we_i) begin
      if (q_addr_i[11:9] == 3'b000) begin
         if (~q_addr_i[0]) rbuf_lo[q_addr_i[8:1]] <= q_data_i[7:0];
         else              rbuf_hi[q_addr_i[8:1]] <= q_data_i[7:0];
      end
      if (q_addr_i == 12'h203 && q_data_i[0] && q_pending) begin
         q_err      <= q_data_i[1];
         q_done_tgl <= ~q_done_tgl;
      end
   end
end

always @(*) begin
   case (q_addr_i)
      12'h200: q_data_o = {13'd0, req_drv, req_wr, q_pending};
      12'h201: q_data_o = req_lba[15:0];
      12'h202: q_data_o = req_lba[31:16];
      12'h204: q_data_o = 16'hA1DE;
      default: q_data_o = (q_addr_i[11:9] == 3'b000)
                        ? {8'h00, q_addr_i[0] ? wbuf_hi[q_addr_i[8:1]] : wbuf_lo[q_addr_i[8:1]]}
                        : 16'h0000;
   endcase
end

// clk_sys domain view of the handshake
reg [2:0] done_sync = 3'b000;
reg [1:0] err_sync  = 2'b00;
always @(posedge clk_sys) begin
   done_sync <= {done_sync[1:0], q_done_tgl};
   err_sync  <= {err_sync[0], q_err};
end
wire q_idle = (done_sync[2] == req_tgl);

///////////////////////////////////////////////////////////////////////////////
// Drive state
///////////////////////////////////////////////////////////////////////////////

reg  [1:0] present = 2'b00;
reg [31:0] total   [0:1];               // sectors
reg [15:0] cyl0    [0:1];               // mount geometry (IDENTIFY), ide.cpp calc_geometry()
reg  [4:0] gheads  [0:1];
reg  [7:0] gspt    [0:1];
reg  [4:0] heads   [0:1];               // current geometry (INIT DEVICE PARAMETERS)
reg  [8:0] spt     [0:1];
reg [15:0] cyls    [0:1];
reg  [5:0] spb     [0:1];               // sectors per block (SET MULTIPLE)
reg        mount_pend = 1'b1;           // push `present` into ide.v
reg  [1:0] geo_pend   = 2'b00;          // work out the mount geometry

integer i;
initial begin
   for (i = 0; i < 2; i = i + 1) begin
      total[i] = 0; cyl0[i] = 0; heads[i] = 16; spt[i] = 256; cyls[i] = 0; spb[i] = 16;
      gheads[i] = 16; gspt[i] = 255;
   end
end


///////////////////////////////////////////////////////////////////////////////
// Task file shadow (ide.cpp ide->regs)
///////////////////////////////////////////////////////////////////////////////

reg  [7:0] r_cmd, r_sc, r_sec, r_err, r_status, r_iosize;
reg [15:0] r_cyl;
reg  [3:0] r_head;
reg        r_drv, r_lba;

wire [7:0] st_out = r_status | (((r_status & (ST_BSY | ST_ERR)) == 8'h00) ? ST_DSC : 8'h00);

// ide.cpp get_cnt()
wire [5:0] cur_spb = spb[r_drv];
wire [7:0] get_cnt = (r_sc == 8'd0 || r_sc > {2'b00, cur_spb}) ? {2'b00, cur_spb} : r_sc;

// IDENTIFY data (ide.cpp ide_img_set, built from the mount geometry)
function [15:0] id_word(input [7:0] n, input [15:0] c0, input [4:0] gh, input [7:0] gs, input [31:0] tot);
   begin
      case (n)
         8'd0:   id_word = 16'h0040;
         8'd1:   id_word = c0;
         8'd3:   id_word = {11'd0, gh};
         8'd4:   id_word = {gs[6:0], 9'd0};       // (uint16_t)(512 * spt)
         8'd5:   id_word = 16'd512;
         8'd6:   id_word = {8'd0, gs};
         8'd10:  id_word = 16'h414F;              // "AO"
         8'd11:  id_word = 16'h4844;              // "HD"
         8'd12:  id_word = 16'h3030;
         8'd13:  id_word = 16'h3030;
         8'd14:  id_word = 16'h3020;
         8'd20:  id_word = 16'd3;
         8'd21:  id_word = 16'd512;
         8'd22:  id_word = 16'd4;
         8'd47:  id_word = 16'h8020;
         8'd48:  id_word = 16'd1;
         8'd49:  id_word = 16'h0200;
         8'd50:  id_word = 16'h4001;
         8'd51:  id_word = 16'h0200;
         8'd52:  id_word = 16'h0200;
         8'd53:  id_word = 16'h0007;
         8'd54:  id_word = c0;
         8'd55:  id_word = {11'd0, gh};
         8'd56:  id_word = {8'd0, gs};
         8'd57:  id_word = tot[15:0];
         8'd58:  id_word = tot[31:16];
         8'd59:  id_word = 16'h0110;
         8'd60:  id_word = tot[15:0];
         8'd61:  id_word = tot[31:16];
         8'd65, 8'd66, 8'd67, 8'd68:
                 id_word = 16'd120;
         8'd80:  id_word = 16'h007E;
         8'd82:  id_word = 16'h4200;
         8'd83:  id_word = 16'h7000;
         8'd84:  id_word = 16'h4000;
         8'd85:  id_word = 16'h4200;
         8'd86:  id_word = 16'h7000;
         8'd87:  id_word = 16'h4000;
         8'd93:  id_word = 16'h630B;
         8'd100: id_word = tot[15:0];
         8'd101: id_word = tot[31:16];
         default:
            id_word = ((n >= 8'd15 && n <= 8'd19) || (n >= 8'd27 && n <= 8'd46)) ? 16'h2020 : 16'h0000;
      endcase
   end
endfunction

///////////////////////////////////////////////////////////////////////////////
// Main state machine
///////////////////////////////////////////////////////////////////////////////

localparam [5:0]
   S_IDLE     = 6'd0,
   S_MOUNT    = 6'd1,
   S_GR       = 6'd2,   // get_regs: read address r_idx
   S_GR_ST    = 6'd3,
   S_SR       = 6'd4,   // set_regs: write address r_idx
   S_SR_NX    = 6'd5,
   S_RESET    = 6'd6,
   S_CMD      = 6'd7,
   S_ERR      = 6'd8,
   S_ID       = 6'd9,   // IDENTIFY: send 256 words
   S_ID_NX    = 6'd10,
   S_LBA1     = 6'd11,  // get_lba
   S_LBA2     = 6'd12,
   S_LBA3     = 6'd13,
   S_RDBLK    = 6'd14,
   S_RDSEC    = 6'd15,
   S_RDWAIT   = 6'd16,
   S_RDCOPY   = 6'd17,
   S_RDCOPYNX = 6'd18,
   S_XFIN     = 6'd19,  // after a block: update lba / count
   S_PUT1     = 6'd20,  // put_lba
   S_PUT2     = 6'd21,
   S_PUT3     = 6'd22,
   S_XDONE    = 6'd23,
   S_WRREQ    = 6'd24,
   S_WRBLK    = 6'd25,
   S_WRCOPY   = 6'd26,
   S_WRCOPYST = 6'd27,
   S_WRSEC    = 6'd28,
   S_WRWAIT   = 6'd29,
   S_DIV      = 6'd30,  // 32 / 13 bit divider
   S_INITP    = 6'd31,
   S_INITP2   = 6'd32,
   S_MG_WR1   = 6'd33,  // management port write: strobe low, gaps
   S_MG_WR2   = 6'd34,
   S_MG_WR3   = 6'd35,
   S_MG_RD1   = 6'd36,  // management port read
   S_MG_RD2   = 6'd37,
   S_MG_RD3   = 6'd38,
   S_NODATA   = 6'd39,
   S_GEO      = 6'd40,  // mount geometry: try heads * spt
   S_GEO2     = 6'd41;

localparam [1:0] M_NONE = 2'd0, M_RD = 2'd1, M_WR = 2'd2;

reg  [5:0] state = S_IDLE;
reg  [5:0] ret_mg;          // return state after a management access
reg  [5:0] ret_regs;        // return state after get_regs / set_regs
reg  [5:0] ret_div;         // return state after a division
reg  [2:0] r_idx;
reg [15:0] mg_q;            // management read data

reg  [1:0] mode = M_NONE;   // ide.cpp IDE_STATE_WAIT_RD / _WAIT_WR
reg        rst_pend = 1'b0; // ide.cpp IDE_STATE_RESET
reg        multi;
reg  [7:0] xirq;            // ide.cpp xfer_irq
reg [31:0] xlba;            // ide.cpp xfer_lba
reg  [7:0] xcnt;            // sectors in the current block
reg  [7:0] xk;              // sector within the block
reg  [8:0] widx;            // word index within a sector (0..256)

reg [20:0] lba_t;

// divider
reg [31:0] dv_q;            // dividend -> quotient
reg [12:0] dv_r;            // remainder
reg [12:0] dv_d;            // divisor
reg  [5:0] dv_n;
wire [13:0] dv_trial = {dv_r, dv_q[31]} - {1'b0, dv_d};

reg [31:0] put_q;           // put_lba: cylinder quotient

// mount geometry search (ide.cpp calc_geometry)
reg        geo_drv;
reg  [1:0] geo_si;          // spt 63 / 127 / 255
reg  [4:0] geo_h;           // heads 4..16
wire [7:0] geo_spt = (geo_si == 2'd0) ? 8'd63 : (geo_si == 2'd1) ? 8'd127 : 8'd255;
wire       geo_ok  = (total[geo_drv] <= 32'd1048576) ? (dv_q <= 32'd1023)
                   : ((dv_q < 32'd16383) || (dv_q < 32'd32767 && geo_h >= 5'd5) || (dv_q <= 32'd65536));

assign busy_o = ~q_idle;

wire [12:0] cur_hspt = heads[r_drv] * spt[r_drv];
wire [31:0] xlba_m1  = xlba - 1'd1;

always @(posedge clk_sys) begin
   if (rst_sys) begin
      state       <= S_IDLE;
      mode        <= M_NONE;
      rst_pend    <= 1'b0;
      ide_write_o <= 1'b0;
      ide_read_o  <= 1'b0;
      mount_pend  <= 1'b1;
   end else case (state)

   // ------------------------------------------------------------------------
   S_IDLE: begin
      if (|geo_pend) begin
         geo_drv <= ~geo_pend[0];
         geo_si  <= 2'd0;
         geo_h   <= 5'd4;
         state   <= S_GEO;
      end else if (mount_pend) begin
         mount_pend      <= 1'b0;
         ide_address_o   <= 5'd6;              // present / use_wait (ide_reg_set(6, ..))
         ide_writedata_o <= {6'd0, 1'b1, 1'b0, 1'b1, 1'b0, 1'b0, present[1], 1'b1, 1'b0, 1'b0, present[0]};
         ide_write_o     <= 1'b1;
         ret_mg          <= S_IDLE;
         state           <= S_MG_WR1;
      end else if (ide_req_i == 3'b110) begin  // reset
         r_idx    <= 3'd0;
         ret_regs <= S_RESET;
         state    <= S_GR;
      end else if (ide_req_i == 3'b100) begin  // new command
         r_idx    <= 3'd0;
         ret_regs <= S_CMD;
         state    <= S_GR;
      end else if (ide_req_i == 3'b101) begin  // data request
         if (mode == M_RD)      state <= S_RDBLK;
         else if (mode == M_WR) state <= S_WRBLK;
         else                   state <= S_ERR;
      end else if (ide_req_i == 3'b000 && rst_pend) begin
         rst_pend <= 1'b0;
         r_status <= ST_RDY;
         r_idx    <= 3'd0;
         ret_regs <= S_IDLE;
         state    <= S_SR;
      end
   end

   // ------------------------------------------------------------------------
   // management port primitives
   S_MG_WR1: begin ide_write_o <= 1'b0; state <= S_MG_WR2; end
   S_MG_WR2: state <= S_MG_WR3;
   S_MG_WR3: state <= ret_mg;

   S_MG_RD1: begin ide_read_o <= 1'b0; state <= S_MG_RD2; end
   S_MG_RD2: begin mg_q <= ide_readdata_i; state <= S_MG_RD3; end
   S_MG_RD3: state <= ret_mg;

   // ------------------------------------------------------------------------
   // ide_get_regs(): read management registers 0..5
   S_GR: begin
      ide_address_o <= {2'b00, r_idx};
      ide_read_o    <= 1'b1;
      ret_mg        <= S_GR_ST;
      state         <= S_MG_RD1;
   end

   S_GR_ST: begin
      case (r_idx)
         3'd1: begin r_sc <= mg_q[7:0]; r_sec <= mg_q[15:8]; end
         3'd2: r_cyl <= mg_q;
         3'd5: begin
            r_cmd  <= mg_q[15:8];
            r_head <= mg_q[3:0];
            r_drv  <= mg_q[4];
            r_lba  <= mg_q[6];
         end
         default: ;
      endcase
      if (r_idx == 3'd5) begin
         r_err    <= 8'h00;
         r_status <= 8'h00;
         state    <= ret_regs;
      end else begin
         r_idx <= r_idx + 1'd1;
         state <= S_GR;
      end
   end

   // ------------------------------------------------------------------------
   // ide_set_regs(): write management registers 0..5
   S_SR: begin
      ide_address_o <= {2'b00, r_idx};
      case (r_idx)
         3'd0:    ide_writedata_o <= {r_err, r_iosize};
         3'd1:    ide_writedata_o <= {r_sec, r_sc};
         3'd2:    ide_writedata_o <= r_cyl;
         3'd5:    ide_writedata_o <= {st_out, 1'b1, r_lba, 1'b1, r_drv, r_head};   // 0xE0 / 0xA0 | drv | head
         default: ide_writedata_o <= 16'h0000;
      endcase
      ide_write_o <= 1'b1;
      ret_mg      <= S_SR_NX;
      state       <= S_MG_WR1;
   end

   S_SR_NX: begin
      if (r_idx == 3'd5) state <= ret_regs;
      else begin
         r_idx <= r_idx + 1'd1;
         state <= S_SR;
      end
   end

   // ------------------------------------------------------------------------
   S_RESET: begin                          // ide_io() req == 6
      r_head   <= 4'd0;
      r_err    <= 8'h00;
      r_sec    <= 8'd1;
      r_sc     <= 8'd1;
      r_cyl    <= present[r_drv] ? 16'h0000 : 16'hFFFF;
      r_status <= ST_BSY;
      r_iosize <= 8'd0;
      mode     <= M_NONE;
      rst_pend <= 1'b1;
      r_idx    <= 3'd0;
      ret_regs <= S_IDLE;
      state    <= S_SR;
   end

   S_ERR: begin
      r_status <= ST_RDY | ST_ERR | ST_IRQ;
      r_err    <= ERR_ABRT;
      r_iosize <= 8'd0;
      mode     <= M_NONE;
      r_idx    <= 3'd0;
      ret_regs <= S_IDLE;
      state    <= S_SR;
   end

   // no-data command completion with r_status already set
   S_NODATA: begin
      r_iosize <= 8'd0;
      r_idx    <= 3'd0;
      ret_regs <= S_IDLE;
      state    <= S_SR;
   end

   // ------------------------------------------------------------------------
   S_CMD: begin                            // ide_io() req == 4, handle_hdd()
      rst_pend <= 1'b0;
      mode     <= M_NONE;
      if (!present[r_drv]) state <= S_ERR;
      else casez (r_cmd)
         8'hEC: begin                      // IDENTIFY
            r_sc     <= 8'd0;
            r_sec    <= 8'd0;
            r_cyl    <= 16'd0;
            r_head   <= 4'd0;
            r_lba    <= 1'b0;
            r_err    <= 8'h00;
            r_iosize <= 8'd1;
            r_status <= ST_RDY | ST_DRQ | ST_IRQ | ST_END;
            widx     <= 9'd0;
            state    <= S_ID;
         end
         8'h20, 8'h21, 8'hC4: begin        // READ (MULTIPLE)
            multi    <= (r_cmd == 8'hC4);
            ret_regs <= S_RDBLK;           // (ret_regs reused as "after get_lba")
            state    <= S_LBA1;
         end
         8'h30, 8'h31, 8'hC5: begin        // WRITE (MULTIPLE)
            multi    <= (r_cmd == 8'hC5);
            xirq     <= 8'h00;
            ret_regs <= S_WRREQ;
            state    <= S_LBA1;
         end
         8'hC6: begin                      // SET MULTIPLE
            if (r_sc > {2'b00, MAX_SPB}) state <= S_ERR;
            else begin
               spb[r_drv] <= (r_sc == 8'd0) ? 6'd1 : r_sc[5:0];
               r_status   <= ST_RDY | ST_IRQ;
               state      <= S_NODATA;
            end
         end
         8'b0001????: begin                // RECALIBRATE
            r_status <= ST_RDY | ST_IRQ;
            r_cyl    <= 16'd0;
            state    <= S_NODATA;
         end
         8'h40, 8'h70, 8'hE3: begin        // READ VERIFY, SEEK, STANDBY IMMEDIATE
            r_status <= ST_RDY | ST_DSC | ST_IRQ;
            state    <= S_NODATA;
         end
         8'h90: begin                      // EXECUTE DEVICE DIAGNOSTIC
            r_err    <= 8'h01;
            r_status <= ST_RDY | ST_DSC | ST_IRQ;
            state    <= S_NODATA;
         end
         8'h91: begin                      // INITIALIZE DEVICE PARAMETERS
            heads[r_drv] <= {1'b0, r_head} + 5'd1;
            spt[r_drv]   <= (r_sc == 8'd0) ? 9'd256 : {1'b0, r_sc};
            state        <= S_INITP;
         end
         default: state <= S_ERR;          // 08 (reset) and everything else
      endcase
   end

   // INITIALIZE DEVICE PARAMETERS: cylinders = total / (heads * spt)
   S_INITP: begin
      dv_q    <= total[r_drv];
      dv_d    <= cur_hspt;
      dv_r    <= 13'd0;
      dv_n    <= 6'd0;
      ret_div <= S_INITP2;
      state   <= S_DIV;
   end

   S_INITP2: begin
      cyls[r_drv] <= (|dv_q[31:16]) ? 16'hFFFF : dv_q[15:0];
      r_status    <= ST_RDY | ST_IRQ;
      state       <= S_NODATA;
   end

   // ------------------------------------------------------------------------
   // IDENTIFY: send 256 words, then set_regs
   S_ID: begin
      if (widx == 9'd256) begin
         r_idx    <= 3'd0;
         ret_regs <= S_IDLE;
         state    <= S_SR;
      end else begin
         ide_address_o   <= 5'd15;
         ide_writedata_o <= id_word(widx[7:0], cyl0[r_drv], gheads[r_drv], gspt[r_drv], total[r_drv]);
         ide_write_o     <= 1'b1;
         ret_mg          <= S_ID_NX;
         state           <= S_MG_WR1;
      end
   end
   S_ID_NX: begin widx <= widx + 1'd1; state <= S_ID; end

   // ------------------------------------------------------------------------
   // get_lba()
   S_LBA1: begin
      lba_t <= r_cyl * heads[r_drv] + r_head;
      state <= S_LBA2;
   end
   S_LBA2: begin
      if (r_lba) xlba <= {4'd0, r_head, r_cyl, r_sec};
      else       xlba <= lba_t * spt[r_drv] + r_sec - 1'd1;
      state <= ret_regs;
   end

   // ------------------------------------------------------------------------
   // read_send_block(): fetch xcnt sectors into the ide.v buffer
   S_RDBLK: begin
      xcnt  <= multi ? get_cnt : 8'd1;
      xk    <= 8'd0;
      state <= S_RDSEC;
   end

   S_RDSEC: begin
      if (xlba + xk >= total[r_drv]) state <= S_ERR;
      else if (q_idle) begin
         req_lba <= xlba + xk;
         req_wr  <= 1'b0;
         req_drv <= r_drv;
         req_tgl <= ~req_tgl;
         state   <= S_RDWAIT;
      end
   end

   S_RDWAIT: begin
      if (q_idle) begin
         if (err_sync[1]) state <= S_ERR;
         else begin
            widx  <= 9'd0;
            state <= S_RDCOPY;
         end
      end
   end

   S_RDCOPY: begin
      if (widx == 9'd256) begin
         if (xk + 1'd1 == xcnt) state <= S_XFIN;
         else begin
            xk    <= xk + 1'd1;
            state <= S_RDSEC;
         end
      end else begin
         ide_address_o   <= 5'd15;
         ide_writedata_o <= {rbuf_hi[widx[7:0]], rbuf_lo[widx[7:0]]};
         ide_write_o     <= 1'b1;
         ret_mg          <= S_RDCOPYNX;
         state           <= S_MG_WR1;
      end
   end
   S_RDCOPYNX: begin widx <= widx + 1'd1; state <= S_RDCOPY; end

   // ------------------------------------------------------------------------
   // common block epilogue: xfer_lba += cnt; sector_count -= cnt; put_lba()
   S_XFIN: begin
      xlba  <= xlba + xcnt;
      r_sc  <= r_sc - xcnt;
      state <= S_PUT1;
   end

   S_PUT1: begin
      if (r_lba) begin
         r_sec  <= xlba_m1[7:0];
         r_cyl  <= xlba_m1[23:8];
         r_head <= xlba_m1[27:24];
         state  <= S_XDONE;
      end else begin
         dv_q    <= xlba_m1;
         dv_d    <= cur_hspt;
         dv_r    <= 13'd0;
         dv_n    <= 6'd0;
         ret_div <= S_PUT2;
         state   <= S_DIV;
      end
   end

   S_PUT2: begin                           // cylinder = q, rest = r
      put_q   <= dv_q;
      dv_q    <= {19'd0, dv_r};
      dv_d    <= {4'd0, spt[r_drv]};
      dv_r    <= 13'd0;
      dv_n    <= 6'd0;
      ret_div <= S_PUT3;
      state   <= S_DIV;
   end

   S_PUT3: begin
      r_cyl  <= put_q[15:0];
      r_head <= dv_q[3:0];
      r_sec  <= dv_r[7:0] + 1'd1;
      state  <= S_XDONE;
   end

   S_XDONE: begin
      if (mode == M_WR) begin
         // write_recv_block() tail
         if (r_sc == 8'd0) begin
            mode     <= M_NONE;
            r_status <= ST_RDY | ST_IRQ;
            r_iosize <= 8'd0;
            r_idx    <= 3'd0;
            ret_regs <= S_IDLE;
            state    <= S_SR;
         end else
            state <= S_WRREQ;
      end else begin
         // read_send_block() tail
         r_iosize <= xcnt;
         r_status <= ST_RDY | ST_DRQ | ST_IRQ | ((r_sc == 8'd0) ? ST_END : 8'h00);
         mode     <= (r_sc == 8'd0) ? M_NONE : M_RD;
         r_idx    <= 3'd0;
         ret_regs <= S_IDLE;
         state    <= S_SR;
      end
   end

   // ------------------------------------------------------------------------
   // write_request_block()
   S_WRREQ: begin
      xcnt     <= multi ? get_cnt : 8'd1;
      r_iosize <= multi ? get_cnt : 8'd1;
      r_status <= ST_RDY | ST_DRQ | xirq;
      xirq     <= ST_IRQ;
      mode     <= M_WR;
      r_idx    <= 3'd0;
      ret_regs <= S_IDLE;
      state    <= S_SR;
   end

   // write_recv_block(): pull xcnt sectors out of the ide.v buffer
   S_WRBLK: begin
      xk    <= 8'd0;
      widx  <= 9'd0;
      state <= S_WRCOPY;
   end

   S_WRCOPY: begin
      if (widx == 9'd256) state <= S_WRSEC;
      else begin
         ide_address_o <= 5'd15;
         ide_read_o    <= 1'b1;
         ret_mg        <= S_WRCOPYST;
         state         <= S_MG_RD1;
      end
   end

   S_WRCOPYST: begin
      widx  <= widx + 1'd1;
      state <= S_WRCOPY;
   end

   S_WRSEC: begin
      if (xlba + xk >= total[r_drv]) state <= S_ERR;
      else if (q_idle) begin
         req_lba <= xlba + xk;
         req_wr  <= 1'b1;
         req_drv <= r_drv;
         req_tgl <= ~req_tgl;
         state   <= S_WRWAIT;
      end
   end

   S_WRWAIT: begin
      if (q_idle) begin
         if (err_sync[1]) state <= S_ERR;
         else if (xk + 1'd1 == xcnt) state <= S_XFIN;
         else begin
            xk    <= xk + 1'd1;
            widx  <= 9'd0;
            state <= S_WRCOPY;
         end
      end
   end

   // ------------------------------------------------------------------------
   // mount geometry: the first heads (4..16) per spt (63, 127, 255) whose
   // cylinder count is small enough, as Main_MiSTer ide.cpp calc_geometry()
   S_GEO: begin
      dv_q    <= total[geo_drv];
      dv_d    <= geo_h * geo_spt;
      dv_r    <= 13'd0;
      dv_n    <= 6'd0;
      ret_div <= S_GEO2;
      state   <= S_DIV;
   end

   S_GEO2: begin
      if (geo_ok || (geo_h == 5'd16 && geo_si == 2'd2)) begin
         gheads[geo_drv]   <= geo_h;
         gspt[geo_drv]     <= geo_spt;
         heads[geo_drv]    <= geo_h;
         spt[geo_drv]      <= {1'b0, geo_spt};
         cyl0[geo_drv]     <= (|dv_q[31:16]) ? 16'hFFFF : dv_q[15:0];
         cyls[geo_drv]     <= (|dv_q[31:16]) ? 16'hFFFF : dv_q[15:0];
         geo_pend[geo_drv] <= 1'b0;
         state             <= S_IDLE;
      end else if (geo_h == 5'd16) begin
         geo_h  <= 5'd4;
         geo_si <= geo_si + 1'd1;
         state  <= S_GEO;
      end else begin
         geo_h  <= geo_h + 1'd1;
         state  <= S_GEO;
      end
   end

   // ------------------------------------------------------------------------
   // restoring divider: dv_q / dv_d -> quotient dv_q, remainder dv_r
   S_DIV: begin
      if (dv_n == 6'd32) state <= ret_div;
      else begin
         dv_n <= dv_n + 1'd1;
         if (!dv_trial[13]) begin
            dv_r <= dv_trial[12:0];
            dv_q <= {dv_q[30:0], 1'b1};
         end else begin
            dv_r <= {dv_r[11:0], dv_q[31]};
            dv_q <= {dv_q[30:0], 1'b0};
         end
      end
   end

   default: state <= S_IDLE;
   endcase

   // mount strobes (after the state machine, so a strobe is never lost)
   // (drive 2 -> master, drive 3 -> slave)
   for (i = 0; i < 2; i = i + 1) begin
      if (img_mounted_i[i]) begin
         present[i] <= (img_size_i != 32'd0);
         total[i]   <= {9'd0, img_size_i[31:9]};
         spb[i]     <= 6'd16;
         geo_pend[i] <= (img_size_i != 32'd0);
         mount_pend <= 1'b1;
      end
   end
end

// write-path buffer (clk_sys writes, QNICE reads)
wire wb_we = (state == S_WRCOPYST) & ~rst_sys;
always @(posedge clk_sys) begin
   if (wb_we) begin
      wbuf_lo[widx[7:0]] <= mg_q[7:0];
      wbuf_hi[widx[7:0]] <= mg_q[15:8];
   end
end

endmodule
