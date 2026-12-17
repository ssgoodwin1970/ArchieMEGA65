----------------------------------------------------------------------------------
-- MiSTer2MEGA65 Framework
--
-- MEGA65 main file that contains the whole machine
--
-- MiSTer2MEGA65 done by sy2002 and MJoergen in 2022 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.globals.all;
use work.types_pkg.all;
use work.video_modes_pkg.all;
use work.vdrives_pkg.all;

library xpm;
use xpm.vcomponents.all;

entity MEGA65_Core is
generic (
   G_BOARD : string                                         -- Which platform are we running on.
);
port (
   --------------------------------------------------------------------------------------------------------
   -- QNICE Clock Domain
   --------------------------------------------------------------------------------------------------------

   -- Get QNICE clock from the framework: for the vdrives as well as for RAMs and ROMs
   qnice_clk_i             : in  std_logic;
   qnice_rst_i             : in  std_logic;

   -- Video and audio mode control
   qnice_dvi_o             : out std_logic;              -- 0=HDMI (with sound), 1=DVI (no sound)
   qnice_video_mode_o      : out video_mode_type;        -- Defined in video_modes_pkg.vhd
   qnice_osm_cfg_scaling_o : out std_logic_vector(8 downto 0);
   qnice_scandoubler_o     : out std_logic;              -- 0 = no scandoubler, 1 = scandoubler
   qnice_audio_mute_o      : out std_logic;
   qnice_audio_filter_o    : out std_logic;
   qnice_zoom_crop_o       : out std_logic;
   qnice_ascal_mode_o      : out std_logic_vector(1 downto 0);
   qnice_ascal_polyphase_o : out std_logic;
   qnice_ascal_triplebuf_o : out std_logic;
   qnice_retro15kHz_o      : out std_logic;              -- 0 = normal frequency, 1 = retro 15 kHz frequency
   qnice_csync_o           : out std_logic;              -- 0 = normal HS/VS, 1 = Composite Sync  

   -- Flip joystick ports
   qnice_flip_joyports_o   : out std_logic;

   -- On-Screen-Menu selections
   qnice_osm_control_i     : in  std_logic_vector(255 downto 0);

   -- QNICE general purpose register
   qnice_gp_reg_i          : in  std_logic_vector(255 downto 0);

   -- Core-specific devices
   qnice_dev_id_i          : in  std_logic_vector(15 downto 0);
   qnice_dev_addr_i        : in  std_logic_vector(27 downto 0);
   qnice_dev_data_i        : in  std_logic_vector(15 downto 0);
   qnice_dev_data_o        : out std_logic_vector(15 downto 0);
   qnice_dev_ce_i          : in  std_logic;
   qnice_dev_we_i          : in  std_logic;
   qnice_dev_wait_o        : out std_logic;

   --------------------------------------------------------------------------------------------------------
   -- HyperRAM Clock Domain
   --------------------------------------------------------------------------------------------------------

   hr_clk_i                : in  std_logic;
   hr_rst_i                : in  std_logic;
   hr_core_write_o         : out std_logic;
   hr_core_read_o          : out std_logic;
   hr_core_address_o       : out std_logic_vector(31 downto 0);
   hr_core_writedata_o     : out std_logic_vector(15 downto 0);
   hr_core_byteenable_o    : out std_logic_vector( 1 downto 0);
   hr_core_burstcount_o    : out std_logic_vector( 7 downto 0);
   hr_core_readdata_i      : in  std_logic_vector(15 downto 0);
   hr_core_readdatavalid_i : in  std_logic;
   hr_core_waitrequest_i   : in  std_logic;
   hr_high_i               : in  std_logic;  -- Core is too fast
   hr_low_i                : in  std_logic;  -- Core is too slow

   --------------------------------------------------------------------------------------------------------
   -- Video Clock Domain
   --------------------------------------------------------------------------------------------------------

   video_clk_o             : out std_logic;
   video_rst_o             : out std_logic;
   video_ce_o              : out std_logic;
   video_ce_ovl_o          : out std_logic;
   video_red_o             : out std_logic_vector(7 downto 0);
   video_green_o           : out std_logic_vector(7 downto 0);
   video_blue_o            : out std_logic_vector(7 downto 0);
   video_vs_o              : out std_logic;
   video_hs_o              : out std_logic;
   video_hblank_o          : out std_logic;
   video_vblank_o          : out std_logic;

   --------------------------------------------------------------------------------------------------------
   -- Core Clock Domain
   --------------------------------------------------------------------------------------------------------

   clk_i                   : in  std_logic;              -- 100 MHz clock

   -- Share clock and reset with the framework
   main_clk_o              : out std_logic;              -- CORE's 54 MHz clock
   main_rst_o              : out std_logic;              -- CORE's reset, synchronized

   -- M2M's reset manager provides 2 signals:
   --    m2m:   Reset the whole machine: Core and Framework
   --    core:  Only reset the core
   main_reset_m2m_i        : in  std_logic;
   main_reset_core_i       : in  std_logic;

   main_pause_core_i       : in  std_logic;

   -- On-Screen-Menu selections
   main_osm_control_i      : in  std_logic_vector(255 downto 0);

   -- QNICE general purpose register converted to main clock domain
   main_qnice_gp_reg_i     : in  std_logic_vector(255 downto 0);

   -- Audio output (Signed PCM)
   main_audio_left_o       : out signed(15 downto 0);
   main_audio_right_o      : out signed(15 downto 0);

   -- M2M Keyboard interface (incl. power led and drive led)
   main_kb_key_num_i       : in  integer range 0 to 79;  -- cycles through all MEGA65 keys
   main_kb_key_pressed_n_i : in  std_logic;              -- low active: debounced feedback: is kb_key_num_i pressed right now?
   main_power_led_o        : out std_logic;
   main_power_led_col_o    : out std_logic_vector(23 downto 0);
   main_drive_led_o        : out std_logic;
   main_drive_led_col_o    : out std_logic_vector(23 downto 0);

   -- Joysticks and paddles input
   main_joy_1_up_n_i       : in  std_logic;
   main_joy_1_down_n_i     : in  std_logic;
   main_joy_1_left_n_i     : in  std_logic;
   main_joy_1_right_n_i    : in  std_logic;
   main_joy_1_fire_n_i     : in  std_logic;
   main_joy_1_up_n_o       : out std_logic;
   main_joy_1_down_n_o     : out std_logic;
   main_joy_1_left_n_o     : out std_logic;
   main_joy_1_right_n_o    : out std_logic;
   main_joy_1_fire_n_o     : out std_logic;
   main_joy_2_up_n_i       : in  std_logic;
   main_joy_2_down_n_i     : in  std_logic;
   main_joy_2_left_n_i     : in  std_logic;
   main_joy_2_right_n_i    : in  std_logic;
   main_joy_2_fire_n_i     : in  std_logic;
   main_joy_2_up_n_o       : out std_logic;
   main_joy_2_down_n_o     : out std_logic;
   main_joy_2_left_n_o     : out std_logic;
   main_joy_2_right_n_o    : out std_logic;
   main_joy_2_fire_n_o     : out std_logic;

   main_pot1_x_i           : in  std_logic_vector(7 downto 0);
   main_pot1_y_i           : in  std_logic_vector(7 downto 0);
   main_pot2_x_i           : in  std_logic_vector(7 downto 0);
   main_pot2_y_i           : in  std_logic_vector(7 downto 0);
   main_rtc_i              : in  std_logic_vector(64 downto 0);

   -- CBM-488/IEC serial port
   iec_reset_n_o           : out std_logic;
   iec_atn_n_o             : out std_logic;
   iec_clk_en_o            : out std_logic;
   iec_clk_n_i             : in  std_logic;
   iec_clk_n_o             : out std_logic;
   iec_data_en_o           : out std_logic;
   iec_data_n_i            : in  std_logic;
   iec_data_n_o            : out std_logic;
   iec_srq_en_o            : out std_logic;
   iec_srq_n_i             : in  std_logic;
   iec_srq_n_o             : out std_logic;

   -- C64 Expansion Port (aka Cartridge Port)
   cart_en_o               : out std_logic;  -- Enable port, active high
   cart_phi2_o             : out std_logic;
   cart_dotclock_o         : out std_logic;
   cart_dma_i              : in  std_logic;
   cart_reset_oe_o         : out std_logic;
   cart_reset_i            : in  std_logic;
   cart_reset_o            : out std_logic;
   cart_game_oe_o          : out std_logic;
   cart_game_i             : in  std_logic;
   cart_game_o             : out std_logic;
   cart_exrom_oe_o         : out std_logic;
   cart_exrom_i            : in  std_logic;
   cart_exrom_o            : out std_logic;
   cart_nmi_oe_o           : out std_logic;
   cart_nmi_i              : in  std_logic;
   cart_nmi_o              : out std_logic;
   cart_irq_oe_o           : out std_logic;
   cart_irq_i              : in  std_logic;
   cart_irq_o              : out std_logic;
   cart_roml_oe_o          : out std_logic;
   cart_roml_i             : in  std_logic;
   cart_roml_o             : out std_logic;
   cart_romh_oe_o          : out std_logic;
   cart_romh_i             : in  std_logic;
   cart_romh_o             : out std_logic;
   cart_ctrl_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_ba_i               : in  std_logic;
   cart_rw_i               : in  std_logic;
   cart_io1_i              : in  std_logic;
   cart_io2_i              : in  std_logic;
   cart_ba_o               : out std_logic;
   cart_rw_o               : out std_logic;
   cart_io1_o              : out std_logic;
   cart_io2_o              : out std_logic;
   cart_addr_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_a_i                : in  unsigned(15 downto 0);
   cart_a_o                : out unsigned(15 downto 0);
   cart_data_oe_o          : out std_logic; -- 0 : tristate (i.e. input), 1 : output
   cart_d_i                : in  unsigned( 7 downto 0);
   cart_d_o                : out unsigned( 7 downto 0)
);
end entity MEGA65_Core;

architecture synthesis of MEGA65_Core is

---------------------------------------------------------------------------------------------
-- Clocks and active high reset signals for each clock domain
---------------------------------------------------------------------------------------------

signal main_clk               : std_logic;               -- Core main clock
signal main_rst               : std_logic;
signal archie_video_clk       : std_logic;               -- Archimedes 96 MHz video clock
signal archie_video_rst       : std_logic;

-- RISC OS ROM loader (QNICE device C_DEV_ARCHIE_ROM -> main clock domain)
signal qnice_rom_cs           : std_logic;
signal qnice_rom_wait         : std_logic;
signal qnice_rom_avm_write    : std_logic;
signal qnice_rom_avm_address  : std_logic_vector(31 downto 0);
signal qnice_rom_avm_wdata    : std_logic_vector(15 downto 0);
signal qnice_rom_avm_wait     : std_logic;
signal main_rom_fifo_write    : std_logic;
signal main_rom_fifo_address  : std_logic_vector(31 downto 0);
signal main_rom_fifo_wdata    : std_logic_vector(15 downto 0);
signal main_rom_busy          : std_logic;
signal main_rom_wr            : std_logic;

-- Archimedes memory: 32-bit Avalon in main clock domain -> HyperRAM
signal main_avm_write         : std_logic;
signal main_avm_read          : std_logic;
signal main_avm_address       : std_logic_vector(19 downto 0);
signal main_avm_writedata     : std_logic_vector(31 downto 0);
signal main_avm_byteenable    : std_logic_vector(3 downto 0);
signal main_avm_burstcount    : std_logic_vector(7 downto 0);
signal main_avm_readdata      : std_logic_vector(31 downto 0);
signal main_avm_readdatavalid : std_logic;
signal main_avm_waitrequest   : std_logic;

signal hr_avm_write           : std_logic;
signal hr_avm_read            : std_logic;
signal hr_avm_address         : std_logic_vector(19 downto 0);
signal hr_avm_writedata       : std_logic_vector(31 downto 0);
signal hr_avm_byteenable      : std_logic_vector(3 downto 0);
signal hr_avm_burstcount      : std_logic_vector(7 downto 0);
signal hr_avm_readdata        : std_logic_vector(31 downto 0);
signal hr_avm_readdatavalid   : std_logic;
signal hr_avm_waitrequest     : std_logic;
signal hr_core_address16      : std_logic_vector(20 downto 0);

signal main_drive_led         : std_logic;
signal main_fd_waitq          : std_logic;                                 -- floppy block waits for the QNICE firmware
signal main_hd_waitq          : std_logic;                                 -- hard disk sector waits for the QNICE firmware
signal main_ide_seen          : unsigned(23 downto 0) := (others => '0');  -- LED stretch after IDE activity
signal main_drive_led_col     : std_logic_vector(23 downto 0);

---------------------------------------------------------------------------------------------
-- main_clk (MiSTer core's clock)
---------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------
-- qnice_clk
---------------------------------------------------------------------------------------------

---------------------------------------------------------------------------------------------
-- Options menu items (line numbers in config.vhd's OPTM_ITEMS, counting from 0)
---------------------------------------------------------------------------------------------

constant C_MENU_HDMI_16_9_50   : natural := 10;
constant C_MENU_HDMI_16_9_60   : natural := 11;
constant C_MENU_HDMI_4_3_50    : natural := 12;
constant C_MENU_HDMI_5_4_50    : natural := 13;
constant C_MENU_HDMI_640_60    : natural := 14;
constant C_MENU_HDMI_720_5994  : natural := 15;
constant C_MENU_SVGA_800_60    : natural := 16;
constant C_MENU_CRT_EMULATION  : natural := 20;
constant C_MENU_HDMI_ZOOM      : natural := 21;
constant C_MENU_IMPROVE_AUDIO  : natural := 22;

---------------------------------------------------------------------------------------------
-- Floppy drives
---------------------------------------------------------------------------------------------

-- main clock domain: fdc1772 <-> archie_sd_bridge
signal main_img_mounted       : std_logic_vector(C_VDNUM - 1 downto 0);   -- 0/1 floppies, 2/3 hard disks
signal main_img_readonly      : std_logic;
signal main_img_size          : std_logic_vector(31 downto 0);
signal main_sd_lba            : std_logic_vector(31 downto 0);
signal main_sd_rd             : std_logic_vector(1 downto 0);
signal main_sd_wr             : std_logic_vector(1 downto 0);
signal main_sd_ack            : std_logic;
signal main_sd_buff_addr      : std_logic_vector(7 downto 0);
signal main_sd_buff_dout      : std_logic_vector(15 downto 0);
signal main_sd_buff_din       : std_logic_vector(15 downto 0);
signal main_sd_buff_wr        : std_logic;

-- QNICE clock domain: archie_sd_bridge <-> vdrives
signal qnice_vd_data_o        : std_logic_vector(15 downto 0);
signal qnice_vd_ce            : std_logic;
signal qnice_vd_we            : std_logic;
signal qnice_br_lba           : std_logic_vector(31 downto 0);
signal qnice_br_rd            : std_logic_vector(1 downto 0);
signal qnice_br_wr            : std_logic_vector(1 downto 0);
signal qnice_br_ack           : std_logic_vector(1 downto 0);
signal qnice_br_din           : std_logic_vector(7 downto 0);
signal qnice_sd_lba           : vd_vec_array(C_VDNUM - 1 downto 0)(31 downto 0);
signal qnice_sd_blk_cnt       : vd_vec_array(C_VDNUM - 1 downto 0)(5 downto 0);
signal qnice_sd_rd            : vd_std_array(C_VDNUM - 1 downto 0);
signal qnice_sd_wr            : vd_std_array(C_VDNUM - 1 downto 0);
signal qnice_sd_ack           : vd_std_array(C_VDNUM - 1 downto 0);
signal qnice_sd_buff_addr     : std_logic_vector(13 downto 0);
signal qnice_sd_buff_dout     : std_logic_vector(7 downto 0);
signal qnice_sd_buff_din      : vd_vec_array(C_VDNUM - 1 downto 0)(7 downto 0);
signal qnice_sd_buff_wr       : std_logic;

-- IDE hard disks (archie_hdd.v): ide.v management port (main clock domain) and the
-- sector port that the firmware serves from the SD card (QNICE clock domain)
signal main_ide_req           : std_logic_vector(2 downto 0);
signal main_ide_address       : std_logic_vector(4 downto 0);
signal main_ide_write         : std_logic;
signal main_ide_writedata     : std_logic_vector(15 downto 0);
signal main_ide_read          : std_logic;
signal main_ide_readdata      : std_logic_vector(15 downto 0);
signal qnice_hdd_ce           : std_logic;
signal qnice_hdd_data         : std_logic_vector(15 downto 0);
signal qnice_cmos_ce          : std_logic;
signal qnice_cmos_data        : std_logic_vector(15 downto 0);

-- QNICE clock domain: disk image mount buffers (in HyperRAM, see C_HMAP_FDBUF)
signal qnice_fdbuf_cs         : std_logic;
signal qnice_fdbuf_wait       : std_logic;
signal qnice_fdbuf_address    : std_logic_vector(31 downto 0);
signal qnice_fdbuf_readdata   : std_logic_vector(15 downto 0);
signal qnice_fdbuf_avm_write  : std_logic;
signal qnice_fdbuf_avm_read   : std_logic;
signal qnice_fdbuf_avm_address: std_logic_vector(31 downto 0);
signal qnice_fdbuf_avm_wdata  : std_logic_vector(15 downto 0);
signal qnice_fdbuf_avm_be     : std_logic_vector(1 downto 0);
signal qnice_fdbuf_avm_burst  : std_logic_vector(7 downto 0);
signal qnice_fdbuf_avm_rdata  : std_logic_vector(15 downto 0);
signal qnice_fdbuf_avm_rvalid : std_logic;
signal qnice_fdbuf_avm_wait   : std_logic;

-- HyperRAM clock domain: floppy buffers and Archimedes memory share the core's HyperRAM port
signal hr_fd_write            : std_logic;
signal hr_fd_read             : std_logic;
signal hr_fd_address          : std_logic_vector(31 downto 0);
signal hr_fd_writedata        : std_logic_vector(15 downto 0);
signal hr_fd_byteenable       : std_logic_vector(1 downto 0);
signal hr_fd_burstcount       : std_logic_vector(7 downto 0);
signal hr_fd_readdata         : std_logic_vector(15 downto 0);
signal hr_fd_readdatavalid    : std_logic;
signal hr_fd_waitrequest      : std_logic;

signal hr_arc_write           : std_logic;
signal hr_arc_read            : std_logic;
signal hr_arc_address         : std_logic_vector(31 downto 0);
signal hr_arc_writedata       : std_logic_vector(15 downto 0);
signal hr_arc_byteenable      : std_logic_vector(1 downto 0);
signal hr_arc_burstcount      : std_logic_vector(7 downto 0);
signal hr_arc_readdata        : std_logic_vector(15 downto 0);
signal hr_arc_readdatavalid   : std_logic;
signal hr_arc_waitrequest     : std_logic;

component archie_sd_bridge is
   port (
      clk_sys           : in  std_logic;
      rst_sys           : in  std_logic;
      fdc_lba_i         : in  std_logic_vector(31 downto 0);
      fdc_rd_i          : in  std_logic_vector(1 downto 0);
      fdc_wr_i          : in  std_logic_vector(1 downto 0);
      fdc_ack_o         : out std_logic;
      fdc_buff_addr_o   : out std_logic_vector(7 downto 0);
      fdc_buff_dout_o   : out std_logic_vector(15 downto 0);
      fdc_buff_wr_o     : out std_logic;
      fdc_buff_din_i    : in  std_logic_vector(15 downto 0);
      clk_q             : in  std_logic;
      rst_q             : in  std_logic;
      vd_lba_o          : out std_logic_vector(31 downto 0);
      vd_rd_o           : out std_logic_vector(1 downto 0);
      vd_wr_o           : out std_logic_vector(1 downto 0);
      vd_ack_i          : in  std_logic_vector(1 downto 0);
      vd_buff_addr_i    : in  std_logic_vector(13 downto 0);
      vd_buff_dout_i    : in  std_logic_vector(7 downto 0);
      vd_buff_wr_i      : in  std_logic;
      vd_buff_din_o     : out std_logic_vector(7 downto 0);
      waitq_o           : out std_logic
   );
end component archie_sd_bridge;

component archie_hdd is
   port (
      clk_sys           : in  std_logic;
      rst_sys           : in  std_logic;
      img_mounted_i     : in  std_logic_vector(1 downto 0);
      img_size_i        : in  std_logic_vector(31 downto 0);
      ide_req_i         : in  std_logic_vector(2 downto 0);
      ide_address_o     : out std_logic_vector(4 downto 0);
      ide_write_o       : out std_logic;
      ide_writedata_o   : out std_logic_vector(15 downto 0);
      ide_read_o        : out std_logic;
      ide_readdata_i    : in  std_logic_vector(15 downto 0);
      busy_o            : out std_logic;
      clk_q             : in  std_logic;
      q_ce_i            : in  std_logic;
      q_we_i            : in  std_logic;
      q_addr_i          : in  std_logic_vector(11 downto 0);
      q_data_i          : in  std_logic_vector(15 downto 0);
      q_data_o          : out std_logic_vector(15 downto 0)
   );
end component archie_hdd;

begin


   -- Tristate all expansion port drivers that we can directly control
   -- @TODO: As soon as we support modules that can act as busmaster, we need to become more flexible here
   cart_ctrl_oe_o       <= '0';
   cart_addr_oe_o       <= '0';
   cart_data_oe_o       <= '0';

   -- Due to a bug in the R5/R6 boards, the cartridge port needs to be enabled for joystick port 2 to work 
   cart_en_o            <= '1';

   cart_reset_oe_o      <= '0';
   cart_game_oe_o       <= '0';
   cart_exrom_oe_o      <= '0';
   cart_nmi_oe_o        <= '0';
   cart_irq_oe_o        <= '0';
   cart_roml_oe_o       <= '0';
   cart_romh_oe_o       <= '0';

   -- Default values for all signals
   cart_phi2_o          <= '0';
   cart_reset_o         <= '1';
   cart_dotclock_o      <= '0';
   cart_game_o          <= '1';
   cart_exrom_o         <= '1';
   cart_nmi_o           <= '1';
   cart_irq_o           <= '1';
   cart_roml_o          <= '0';
   cart_romh_o          <= '0';
   cart_ba_o            <= '0';
   cart_rw_o            <= '0';
   cart_io1_o           <= '0';
   cart_io2_o           <= '0';
   cart_a_o             <= (others => '0');
   cart_d_o             <= (others => '0');

   main_joy_1_up_n_o    <= '1';
   main_joy_1_down_n_o  <= '1';
   main_joy_1_left_n_o  <= '1';
   main_joy_1_right_n_o <= '1';
   main_joy_1_fire_n_o  <= '1';
   main_joy_2_up_n_o    <= '1';
   main_joy_2_down_n_o  <= '1';
   main_joy_2_left_n_o  <= '1';
   main_joy_2_right_n_o <= '1';
   main_joy_2_fire_n_o  <= '1';


   -- MMCME2_ADV clock generators:
   --   @TODO YOURCORE:       54 MHz
   clk_gen : entity work.clk
      port map (
         sys_clk_i         => clk_i,           -- expects 100 MHz
         main_clk_o        => main_clk,        -- Archimedes 42 MHz system clock
         main_rst_o        => main_rst,        -- CORE's reset, synchronized
         video_clk_o       => archie_video_clk, -- Archimedes 96 MHz video clock
         video_rst_o       => archie_video_rst
      ); -- clk_gen

   main_clk_o  <= main_clk;
   main_rst_o  <= main_rst;
   video_clk_o <= archie_video_clk;
   video_rst_o <= archie_video_rst;

   ---------------------------------------------------------------------------------------------
   -- main_clk (MiSTer core's clock)
   ---------------------------------------------------------------------------------------------

   -- MEGA65's power led: By default, it is on and glows green when the MEGA65 is powered on.
   -- We switch it to blue when a long reset is detected and as long as the user keeps pressing the preset button
   main_power_led_o     <= '1';
   main_power_led_col_o <= x"0000FF" when main_reset_m2m_i else x"00FF00";

   -- main.vhd contains the actual MiSTer core
   i_main : entity work.main
      generic map (
         G_VDNUM              => C_VDNUM
      )
      port map (
         clk_main_i           => main_clk,
         reset_soft_i         => main_reset_core_i,
         reset_hard_i         => main_reset_m2m_i,
         pause_i              => main_pause_core_i,

         clk_main_speed_i     => CORE_CLK_SPEED,

         clk_video_i          => archie_video_clk,

         -- Video output
         -- This is PAL 720x576 @ 50 Hz (pixel clock 27 MHz), but synchronized to main_clk (54 MHz).
         video_ce_o           => video_ce_o,
         video_ce_ovl_o       => video_ce_ovl_o,
         video_red_o          => video_red_o,
         video_green_o        => video_green_o,
         video_blue_o         => video_blue_o,
         video_vs_o           => video_vs_o,
         video_hs_o           => video_hs_o,
         video_hblank_o       => video_hblank_o,
         video_vblank_o       => video_vblank_o,

         -- audio output (pcm format, signed values)
         audio_left_o         => main_audio_left_o,
         audio_right_o        => main_audio_right_o,

         -- M2M Keyboard interface
         kb_key_num_i         => main_kb_key_num_i,
         kb_key_pressed_n_i   => main_kb_key_pressed_n_i,

         -- MEGA65 joysticks and paddles/mouse/potentiometers
         joy_1_up_n_i         => main_joy_1_up_n_i ,
         joy_1_down_n_i       => main_joy_1_down_n_i,
         joy_1_left_n_i       => main_joy_1_left_n_i,
         joy_1_right_n_i      => main_joy_1_right_n_i,
         joy_1_fire_n_i       => main_joy_1_fire_n_i,

         joy_2_up_n_i         => main_joy_2_up_n_i,
         joy_2_down_n_i       => main_joy_2_down_n_i,
         joy_2_left_n_i       => main_joy_2_left_n_i,
         joy_2_right_n_i      => main_joy_2_right_n_i,
         joy_2_fire_n_i       => main_joy_2_fire_n_i,

         pot1_x_i             => main_pot1_x_i,
         pot1_y_i             => main_pot1_y_i,
         pot2_x_i             => main_pot2_x_i,
         pot2_y_i             => main_pot2_y_i,

         rom_wr_i             => main_rom_wr,
         rom_addr_i           => main_rom_fifo_address(20 downto 0),
         rom_data_i           => main_rom_fifo_wdata(7 downto 0),
         rom_busy_o           => main_rom_busy,

         avm_write_o          => main_avm_write,
         avm_read_o           => main_avm_read,
         avm_address_o        => main_avm_address,
         avm_writedata_o      => main_avm_writedata,
         avm_byteenable_o     => main_avm_byteenable,
         avm_burstcount_o     => main_avm_burstcount,
         avm_readdata_i       => main_avm_readdata,
         avm_readdatavalid_i  => main_avm_readdatavalid,
         avm_waitrequest_i    => main_avm_waitrequest,

         img_mounted_i        => main_img_mounted(1 downto 0),
         img_size_i           => main_img_size,
         img_wp_i             => main_img_readonly,
         sd_lba_o             => main_sd_lba,
         sd_rd_o              => main_sd_rd,
         sd_wr_o              => main_sd_wr,
         sd_ack_i             => main_sd_ack,
         sd_buff_addr_i       => main_sd_buff_addr,
         sd_buff_dout_i       => main_sd_buff_dout,
         sd_buff_din_o        => main_sd_buff_din,
         sd_buff_wr_i         => main_sd_buff_wr,

         ide_req_o            => main_ide_req,
         ide_address_i        => main_ide_address,
         ide_write_i          => main_ide_write,
         ide_writedata_i      => main_ide_writedata,
         ide_read_i           => main_ide_read,
         ide_readdata_o       => main_ide_readdata,

         qnice_clk_i          => qnice_clk_i,
         cmos_ce_i            => qnice_cmos_ce,
         cmos_we_i            => qnice_dev_we_i,
         cmos_addr_i          => qnice_dev_addr_i(11 downto 0),
         cmos_data_i          => qnice_dev_data_i,
         cmos_data_o          => qnice_cmos_data,

         drive_led_o          => main_drive_led,
         drive_led_col_o      => main_drive_led_col
      ); -- i_main

   ---------------------------------------------------------------------------------------------
   -- Archimedes memory: main clock domain (42 MHz, 32 bit) -> HyperRAM (100 MHz, 16 bit)
   -- The core owns a 4 MB window of HyperRAM starting at C_HMAP_ARCHIE (4 MB):
   --    0..2 MB: Archimedes RAM, 2..4 MB: RISC OS ROM
   ---------------------------------------------------------------------------------------------

   i_avm_fifo_archie : entity work.avm_fifo
      generic map (
         G_WR_DEPTH     => 16,
         G_RD_DEPTH     => 16,
         G_FILL_SIZE    => 1,
         G_ADDRESS_SIZE => 20,
         G_DATA_SIZE    => 32
      )
      port map (
         s_clk_i               => main_clk,
         s_rst_i               => main_rst,
         s_avm_waitrequest_o   => main_avm_waitrequest,
         s_avm_write_i         => main_avm_write,
         s_avm_read_i          => main_avm_read,
         s_avm_address_i       => main_avm_address,
         s_avm_writedata_i     => main_avm_writedata,
         s_avm_byteenable_i    => main_avm_byteenable,
         s_avm_burstcount_i    => main_avm_burstcount,
         s_avm_readdata_o      => main_avm_readdata,
         s_avm_readdatavalid_o => main_avm_readdatavalid,
         m_clk_i               => hr_clk_i,
         m_rst_i               => hr_rst_i,
         m_avm_waitrequest_i   => hr_avm_waitrequest,
         m_avm_write_o         => hr_avm_write,
         m_avm_read_o          => hr_avm_read,
         m_avm_address_o       => hr_avm_address,
         m_avm_writedata_o     => hr_avm_writedata,
         m_avm_byteenable_o    => hr_avm_byteenable,
         m_avm_burstcount_o    => hr_avm_burstcount,
         m_avm_readdata_i      => hr_avm_readdata,
         m_avm_readdatavalid_i => hr_avm_readdatavalid
      ); -- i_avm_fifo_archie

   i_avm_decrease_archie : entity work.avm_decrease
      generic map (
         G_SLAVE_ADDRESS_SIZE  => 20,
         G_SLAVE_DATA_SIZE     => 32,
         G_MASTER_ADDRESS_SIZE => 21,
         G_MASTER_DATA_SIZE    => 16
      )
      port map (
         clk_i                 => hr_clk_i,
         rst_i                 => hr_rst_i,
         s_avm_write_i         => hr_avm_write,
         s_avm_read_i          => hr_avm_read,
         s_avm_address_i       => hr_avm_address,
         s_avm_writedata_i     => hr_avm_writedata,
         s_avm_byteenable_i    => hr_avm_byteenable,
         s_avm_burstcount_i    => hr_avm_burstcount,
         s_avm_readdata_o      => hr_avm_readdata,
         s_avm_readdatavalid_o => hr_avm_readdatavalid,
         s_avm_waitrequest_o   => hr_avm_waitrequest,
         m_avm_write_o         => hr_arc_write,
         m_avm_read_o          => hr_arc_read,
         m_avm_address_o       => hr_core_address16,
         m_avm_writedata_o     => hr_arc_writedata,
         m_avm_byteenable_o    => hr_arc_byteenable,
         m_avm_burstcount_o    => hr_arc_burstcount,
         m_avm_readdata_i      => hr_arc_readdata,
         m_avm_readdatavalid_i => hr_arc_readdatavalid,
         m_avm_waitrequest_i   => hr_arc_waitrequest
      ); -- i_avm_decrease_archie

   -- HyperRAM address is in 16-bit words; C_HMAP_ARCHIE is in units of 4k words
   hr_arc_address <= std_logic_vector(shift_left(resize(unsigned(C_HMAP_ARCHIE), 32), 12) + resize(unsigned(hr_core_address16), 32));

   -- The Archimedes and the floppy mount buffers (QNICE) share the core's HyperRAM port
   i_avm_arbit_archie : entity work.avm_arbit
      generic map (
         G_PREFER_SWAP  => false,
         G_FREQ_HZ      => BOARD_CLK_SPEED,
         G_ADDRESS_SIZE => 32,
         G_DATA_SIZE    => 16
      )
      port map (
         clk_i                  => hr_clk_i,
         rst_i                  => hr_rst_i,
         s0_avm_write_i         => hr_arc_write,
         s0_avm_read_i          => hr_arc_read,
         s0_avm_address_i       => hr_arc_address,
         s0_avm_writedata_i     => hr_arc_writedata,
         s0_avm_byteenable_i    => hr_arc_byteenable,
         s0_avm_burstcount_i    => hr_arc_burstcount,
         s0_avm_readdata_o      => hr_arc_readdata,
         s0_avm_readdatavalid_o => hr_arc_readdatavalid,
         s0_avm_waitrequest_o   => hr_arc_waitrequest,
         s1_avm_write_i         => hr_fd_write,
         s1_avm_read_i          => hr_fd_read,
         s1_avm_address_i       => hr_fd_address,
         s1_avm_writedata_i     => hr_fd_writedata,
         s1_avm_byteenable_i    => hr_fd_byteenable,
         s1_avm_burstcount_i    => hr_fd_burstcount,
         s1_avm_readdata_o      => hr_fd_readdata,
         s1_avm_readdatavalid_o => hr_fd_readdatavalid,
         s1_avm_waitrequest_o   => hr_fd_waitrequest,
         m_avm_write_o          => hr_core_write_o,
         m_avm_read_o           => hr_core_read_o,
         m_avm_address_o        => hr_core_address_o,
         m_avm_writedata_o      => hr_core_writedata_o,
         m_avm_byteenable_o     => hr_core_byteenable_o,
         m_avm_burstcount_o     => hr_core_burstcount_o,
         m_avm_readdata_i       => hr_core_readdata_i,
         m_avm_readdatavalid_i  => hr_core_readdatavalid_i,
         m_avm_waitrequest_i    => hr_core_waitrequest_i
      ); -- i_avm_arbit_archie

   ---------------------------------------------------------------------------------------------
   -- Audio and video settings (QNICE clock domain)
   ---------------------------------------------------------------------------------------------

   -- Due to a discussion on the MEGA65 discord (https://discord.com/channels/719326990221574164/794775503818588200/1039457688020586507)
   -- we decided to choose a naming convention for the PAL modes that might be more intuitive for the end users than it is
   -- for the programmers: "4:3" means "meant to be run on a 4:3 monitor", "5:4 on a 5:4 monitor".
   -- The technical reality is though, that in our "5:4" mode we are actually doing a 4/3 aspect ratio adjustment
   -- while in the 4:3 mode we are outputting a 5:4 image. This is kind of odd, but it seemed that our 4/3 aspect ratio
   -- adjusted image looks best on a 5:4 monitor and the other way round.
   -- Not sure if this will stay forever or if we will come up with a better naming convention.
   qnice_video_mode_o <= C_VIDEO_SVGA_800_60   when qnice_osm_control_i(C_MENU_SVGA_800_60)    = '1' else
                         C_VIDEO_HDMI_720_5994 when qnice_osm_control_i(C_MENU_HDMI_720_5994)  = '1' else
                         C_VIDEO_HDMI_640_60   when qnice_osm_control_i(C_MENU_HDMI_640_60)    = '1' else
                         C_VIDEO_HDMI_5_4_50   when qnice_osm_control_i(C_MENU_HDMI_5_4_50)    = '1' else
                         C_VIDEO_HDMI_4_3_50   when qnice_osm_control_i(C_MENU_HDMI_4_3_50)    = '1' else
                         C_VIDEO_HDMI_16_9_60  when qnice_osm_control_i(C_MENU_HDMI_16_9_60)   = '1' else
                         C_VIDEO_HDMI_16_9_50;

   -- Use On-Screen-Menu selections to configure several audio and video settings
   -- Video and audio mode control
   qnice_dvi_o                <= '0';                                         -- 0=HDMI (with sound), 1=DVI (no sound)
   qnice_scandoubler_o        <= '0';                                         -- no scandoubler
   qnice_audio_mute_o         <= '0';                                         -- audio is not muted
   qnice_audio_filter_o       <= qnice_osm_control_i(C_MENU_IMPROVE_AUDIO);   -- 0 = raw audio, 1 = use filters from globals.vhd
   qnice_zoom_crop_o          <= qnice_osm_control_i(C_MENU_HDMI_ZOOM);       -- 0 = no zoom/crop
   
   -- These two signals are often used as a pair (i.e. both '1'), particularly when
   -- you want to run old analog cathode ray tube monitors or TVs (via SCART)
   -- If you want to provide your users a choice, then a good choice is:
   --    "Standard VGA":                     qnice_retro15kHz_o=0 and qnice_csync_o=0
   --    "Retro 15 kHz with HSync and VSync" qnice_retro15kHz_o=1 and qnice_csync_o=0
   --    "Retro 15 kHz with CSync"           qnice_retro15kHz_o=1 and qnice_csync_o=1
   qnice_retro15kHz_o         <= '0';
   qnice_csync_o              <= '0';
   qnice_osm_cfg_scaling_o    <= (others => '1');

   -- ascal filters that are applied while processing the input
   -- 00 : Nearest Neighbour
   -- 01 : Bilinear
   -- 10 : Sharp Bilinear
   -- 11 : Bicubic
   qnice_ascal_mode_o         <= "00";

   -- If polyphase is '1' then the ascal filter mode is ignored and polyphase filters are used instead
   -- @TODO: Right now, the filters are hardcoded in the M2M framework, we need to make them changeable inside m2m-rom.asm
   qnice_ascal_polyphase_o    <= qnice_osm_control_i(C_MENU_CRT_EMULATION);

   -- ascal triple-buffering
   -- @TODO: Right now, the M2M framework only supports OFF, so do not touch until the framework is upgraded
   qnice_ascal_triplebuf_o    <= '0';

   -- Flip joystick ports (i.e. the joystick in port 2 is used as joystick 1 and vice versa)
   qnice_flip_joyports_o      <= '0';

   ---------------------------------------------------------------------------------------------
   -- Core specific device handling (QNICE clock domain)
   ---------------------------------------------------------------------------------------------

   core_specific_devices : process(all)
   begin
      -- make sure that this is x"EEEE" by default and avoid a register here by having this default value
      qnice_dev_data_o     <= x"EEEE";
      qnice_dev_wait_o     <= '0';

      qnice_vd_ce          <= '0';
      qnice_vd_we          <= '0';
      qnice_fdbuf_cs       <= '0';
      qnice_hdd_ce         <= '0';
      qnice_cmos_ce        <= '0';

      case qnice_dev_id_i is

         -- Virtual drives (vdrives.vhd)
         when C_DEV_ARCHIE_VD =>
            qnice_vd_ce          <= qnice_dev_ce_i;
            qnice_vd_we          <= qnice_dev_we_i;
            qnice_dev_data_o     <= qnice_vd_data_o;

         -- Disk image mount buffers: one byte per QNICE address, stored packed in HyperRAM
         when C_DEV_ARCHIE_FD0 | C_DEV_ARCHIE_FD1 =>
            qnice_fdbuf_cs       <= qnice_dev_ce_i;
            qnice_dev_wait_o     <= qnice_fdbuf_wait;
            if qnice_dev_addr_i(0) = '1' then
               qnice_dev_data_o  <= x"00" & qnice_fdbuf_readdata(15 downto 8);
            else
               qnice_dev_data_o  <= x"00" & qnice_fdbuf_readdata(7 downto 0);
            end if;

         -- IDE hard disks: sector port (archie_hdd.v), 4k window 0 only
         when C_DEV_ARCHIE_HDD =>
            if qnice_dev_addr_i(27 downto 12) = x"0000" then
               qnice_hdd_ce      <= qnice_dev_ce_i;
               qnice_dev_data_o  <= qnice_hdd_data;
            end if;

         -- CMOS RAM (archie_cmos.v inside archie_main), 4k window 0 only
         when C_DEV_ARCHIE_CMOS =>
            if qnice_dev_addr_i(27 downto 12) = x"0000" then
               qnice_cmos_ce     <= qnice_dev_ce_i;
               qnice_dev_data_o  <= qnice_cmos_data;
            end if;

         -- RISC OS ROM loader: write-only byte stream (see i_qnice2rom below)
         when C_DEV_ARCHIE_ROM =>
            qnice_dev_wait_o     <= qnice_rom_wait;

         when others => null;
      end case;
   end process core_specific_devices;

   ---------------------------------------------------------------------------------------------
   -- RISC OS ROM loader: QNICE writes the ROM file byte by byte into device C_DEV_ARCHIE_ROM
   -- (one byte per QNICE word, byte address = 4k window * 4096 + offset). The bytes cross into
   -- the main clock domain through an Avalon FIFO and archie_main.v packs them into 32-bit words.
   -- Window 0xFFFF is the framework's control/status register area and is ignored.
   ---------------------------------------------------------------------------------------------

   qnice_rom_cs <= '1' when qnice_dev_id_i = C_DEV_ARCHIE_ROM and qnice_dev_ce_i = '1' and qnice_dev_we_i = '1'
                            and qnice_dev_addr_i(27 downto 12) /= x"FFFF"
                   else '0';

   i_qnice2rom : entity work.qnice2hyperram
      port map (
         clk_i                 => qnice_clk_i,
         rst_i                 => qnice_rst_i,
         s_qnice_wait_o        => qnice_rom_wait,
         s_qnice_address_i     => x"0" & qnice_dev_addr_i,
         s_qnice_cs_i          => qnice_rom_cs,
         s_qnice_write_i       => '1',
         s_qnice_writedata_i   => qnice_dev_data_i,
         s_qnice_byteenable_i  => "11",
         s_qnice_readdata_o    => open,
         m_avm_write_o         => qnice_rom_avm_write,
         m_avm_read_o          => open,
         m_avm_address_o       => qnice_rom_avm_address,
         m_avm_writedata_o     => qnice_rom_avm_wdata,
         m_avm_byteenable_o    => open,
         m_avm_burstcount_o    => open,
         m_avm_readdata_i      => (others => '0'),
         m_avm_readdatavalid_i => '0',
         m_avm_waitrequest_i   => qnice_rom_avm_wait
      ); -- i_qnice2rom

   i_avm_fifo_rom : entity work.avm_fifo
      generic map (
         G_WR_DEPTH     => 16,
         G_RD_DEPTH     => 16,
         G_FILL_SIZE    => 1,
         G_ADDRESS_SIZE => 32,
         G_DATA_SIZE    => 16
      )
      port map (
         s_clk_i               => qnice_clk_i,
         s_rst_i               => qnice_rst_i,
         s_avm_waitrequest_o   => qnice_rom_avm_wait,
         s_avm_write_i         => qnice_rom_avm_write,
         s_avm_read_i          => '0',
         s_avm_address_i       => qnice_rom_avm_address,
         s_avm_writedata_i     => qnice_rom_avm_wdata,
         s_avm_byteenable_i    => "11",
         s_avm_burstcount_i    => x"01",
         s_avm_readdata_o      => open,
         s_avm_readdatavalid_o => open,
         m_clk_i               => main_clk,
         m_rst_i               => main_rst,
         m_avm_waitrequest_i   => main_rom_busy,
         m_avm_write_o         => main_rom_fifo_write,
         m_avm_read_o          => open,
         m_avm_address_o       => main_rom_fifo_address,
         m_avm_writedata_o     => main_rom_fifo_wdata,
         m_avm_byteenable_o    => open,
         m_avm_burstcount_o    => open,
         m_avm_readdata_i      => (others => '0'),
         m_avm_readdatavalid_i => '0'
      ); -- i_avm_fifo_rom

   main_rom_wr <= main_rom_fifo_write and not main_rom_busy;

   ---------------------------------------------------------------------------------------------
   -- Dual Clocks
   ---------------------------------------------------------------------------------------------

   -- Put your dual-clock devices such as RAMs and ROMs here
   --
   -- Use the M2M framework's official RAM/ROM: dualport_2clk_ram
   -- and make sure that the you configure the port that works with QNICE as a falling edge
   -- by setting G_FALLING_A or G_FALLING_B (depending on which port you use) to true.

   ---------------------------------------------------------------------------------------
   -- Floppy drives 0 and 1: M2M virtual drives
   --
   -- The firmware copies a mounted .adf into its mount buffer (C_DEV_ARCHIE_FD0/1, kept in
   -- HyperRAM at C_HMAP_FDBUF) and serves 512-byte blocks from there through vdrives.vhd.
   -- archie_sd_bridge.v turns this into the 16-bit block interface fdc1772 expects.
   ---------------------------------------------------------------------------------------

   -- Drive LED white (bring-up diagnostic): the Archie waits for the QNICE firmware to deliver
   -- a floppy block or a hard disk sector, or the hard disk saw a command recently.
   -- Any IDE request (RISC OS wrote a command to the hard disk) keeps the LED white for
   -- about 0.4 s, so that even a single command is visible.
   ide_led_stretch : process(main_clk)
   begin
      if rising_edge(main_clk) then
         if main_ide_req /= "000" or main_hd_waitq = '1' then
            main_ide_seen <= (others => '1');
         elsif main_ide_seen /= 0 then
            main_ide_seen <= main_ide_seen - 1;
         end if;
      end if;
   end process ide_led_stretch;

   main_drive_led_o     <= main_drive_led or main_fd_waitq or main_hd_waitq or or(main_ide_seen);
   main_drive_led_col_o <= x"FFFFFF" when (main_fd_waitq or main_hd_waitq or or(main_ide_seen)) = '1' else main_drive_led_col;

   i_vdrives : entity work.vdrives
      generic map (
         VDNUM       => C_VDNUM
      )
      port map
      (
         clk_qnice_i       => qnice_clk_i,
         clk_core_i        => main_clk,
         reset_core_i      => main_reset_core_i,

         -- Core clock domain
         img_mounted_o     => main_img_mounted,
         img_readonly_o    => main_img_readonly,
         img_size_o        => main_img_size,
         img_type_o        => open,
         drive_mounted_o   => open,
         cache_dirty_o     => open,
         cache_flushing_o  => open,

         -- QNICE clock domain
         sd_lba_i          => qnice_sd_lba,
         sd_blk_cnt_i      => qnice_sd_blk_cnt,
         sd_rd_i           => qnice_sd_rd,
         sd_wr_i           => qnice_sd_wr,
         sd_ack_o          => qnice_sd_ack,

         sd_buff_addr_o    => qnice_sd_buff_addr,
         sd_buff_dout_o    => qnice_sd_buff_dout,
         sd_buff_din_i     => qnice_sd_buff_din,
         sd_buff_wr_o      => qnice_sd_buff_wr,

         qnice_addr_i      => qnice_dev_addr_i,
         qnice_data_i      => qnice_dev_data_i,
         qnice_data_o      => qnice_vd_data_o,
         qnice_ce_i        => qnice_vd_ce,
         qnice_we_i        => qnice_vd_we
      ); -- i_vdrives

   -- Drives 0/1 (floppies) go through archie_sd_bridge. Drives 2/3 (hard disks) only use
   -- vdrives for the mount strobes: their sectors go through archie_hdd's own port.
   gen_vd_wiring : for i in 0 to C_VDNUM - 1 generate
      qnice_sd_lba(i)      <= qnice_br_lba;
      qnice_sd_blk_cnt(i)  <= (others => '0');                  -- one 512-byte block per request
      qnice_sd_buff_din(i) <= qnice_br_din;
      gen_fd : if i < 2 generate
         qnice_sd_rd(i)    <= qnice_br_rd(i);
         qnice_sd_wr(i)    <= qnice_br_wr(i);
         qnice_br_ack(i)   <= qnice_sd_ack(i);
      end generate gen_fd;
      gen_hd : if i >= 2 generate
         qnice_sd_rd(i)    <= '0';
         qnice_sd_wr(i)    <= '0';
      end generate gen_hd;
   end generate gen_vd_wiring;

   i_sd_bridge : archie_sd_bridge
      port map (
         clk_sys           => main_clk,
         rst_sys           => main_rst,
         fdc_lba_i         => main_sd_lba,
         fdc_rd_i          => main_sd_rd,
         fdc_wr_i          => main_sd_wr,
         fdc_ack_o         => main_sd_ack,
         fdc_buff_addr_o   => main_sd_buff_addr,
         fdc_buff_dout_o   => main_sd_buff_dout,
         fdc_buff_wr_o     => main_sd_buff_wr,
         fdc_buff_din_i    => main_sd_buff_din,
         clk_q             => qnice_clk_i,
         rst_q             => qnice_rst_i,
         vd_lba_o          => qnice_br_lba,
         vd_rd_o           => qnice_br_rd,
         vd_wr_o           => qnice_br_wr,
         vd_ack_i          => qnice_br_ack,
         vd_buff_addr_i    => qnice_sd_buff_addr,
         vd_buff_dout_i    => qnice_sd_buff_dout,
         vd_buff_wr_i      => qnice_sd_buff_wr,
         vd_buff_din_o     => qnice_br_din,
         waitq_o           => main_fd_waitq
      ); -- i_sd_bridge

   ---------------------------------------------------------------------------------------
   -- IDE hard disks: archie_hdd.v plays the MiSTer HPS for ide.v and asks the firmware for
   -- one 512-byte sector at a time; the firmware reads the .hdf straight from the SD card.
   ---------------------------------------------------------------------------------------

   i_hdd : archie_hdd
      port map (
         clk_sys           => main_clk,
         rst_sys           => main_rst,
         img_mounted_i     => main_img_mounted(3 downto 2),
         img_size_i        => main_img_size,
         ide_req_i         => main_ide_req,
         ide_address_o     => main_ide_address,
         ide_write_o       => main_ide_write,
         ide_writedata_o   => main_ide_writedata,
         ide_read_o        => main_ide_read,
         ide_readdata_i    => main_ide_readdata,
         busy_o            => main_hd_waitq,
         clk_q             => qnice_clk_i,
         q_ce_i            => qnice_hdd_ce,
         q_we_i            => qnice_dev_we_i,
         q_addr_i          => qnice_dev_addr_i(11 downto 0),
         q_data_i          => qnice_dev_data_i,
         q_data_o          => qnice_hdd_data
      ); -- i_hdd

   ---------------------------------------------------------------------------------------
   -- Disk image mount buffers in HyperRAM
   --
   -- QNICE byte address n of drive d (device C_DEV_ARCHIE_FD0 + d) is stored in the
   -- 16-bit HyperRAM word C_HMAP_FDBUF*4096 + d*512K + n/2, low byte = even n.
   -- 1 MB per drive: enough for an 800K .adf.
   ---------------------------------------------------------------------------------------

   qnice_fdbuf_address <= std_logic_vector(
                             shift_left(resize(unsigned(C_HMAP_FDBUF), 32), 12)
                           + shift_left(resize(unsigned(qnice_dev_id_i(0 downto 0)), 32), 19)
                           + resize(unsigned(qnice_dev_addr_i(19 downto 1)), 32));

   i_qnice2fdbuf : entity work.qnice2hyperram
      port map (
         clk_i                 => qnice_clk_i,
         rst_i                 => qnice_rst_i,
         s_qnice_wait_o        => qnice_fdbuf_wait,
         s_qnice_address_i     => qnice_fdbuf_address,
         s_qnice_cs_i          => qnice_fdbuf_cs,
         s_qnice_write_i       => qnice_dev_we_i,
         s_qnice_writedata_i   => qnice_dev_data_i(7 downto 0) & qnice_dev_data_i(7 downto 0),
         s_qnice_byteenable_i  => qnice_dev_addr_i(0) & not qnice_dev_addr_i(0),
         s_qnice_readdata_o    => qnice_fdbuf_readdata,
         m_avm_write_o         => qnice_fdbuf_avm_write,
         m_avm_read_o          => qnice_fdbuf_avm_read,
         m_avm_address_o       => qnice_fdbuf_avm_address,
         m_avm_writedata_o     => qnice_fdbuf_avm_wdata,
         m_avm_byteenable_o    => qnice_fdbuf_avm_be,
         m_avm_burstcount_o    => qnice_fdbuf_avm_burst,
         m_avm_readdata_i      => qnice_fdbuf_avm_rdata,
         m_avm_readdatavalid_i => qnice_fdbuf_avm_rvalid,
         m_avm_waitrequest_i   => qnice_fdbuf_avm_wait
      ); -- i_qnice2fdbuf

   i_avm_fifo_fdbuf : entity work.avm_fifo
      generic map (
         G_WR_DEPTH     => 16,
         G_RD_DEPTH     => 16,
         G_FILL_SIZE    => 1,
         G_ADDRESS_SIZE => 32,
         G_DATA_SIZE    => 16
      )
      port map (
         s_clk_i               => qnice_clk_i,
         s_rst_i               => qnice_rst_i,
         s_avm_waitrequest_o   => qnice_fdbuf_avm_wait,
         s_avm_write_i         => qnice_fdbuf_avm_write,
         s_avm_read_i          => qnice_fdbuf_avm_read,
         s_avm_address_i       => qnice_fdbuf_avm_address,
         s_avm_writedata_i     => qnice_fdbuf_avm_wdata,
         s_avm_byteenable_i    => qnice_fdbuf_avm_be,
         s_avm_burstcount_i    => qnice_fdbuf_avm_burst,
         s_avm_readdata_o      => qnice_fdbuf_avm_rdata,
         s_avm_readdatavalid_o => qnice_fdbuf_avm_rvalid,
         m_clk_i               => hr_clk_i,
         m_rst_i               => hr_rst_i,
         m_avm_waitrequest_i   => hr_fd_waitrequest,
         m_avm_write_o         => hr_fd_write,
         m_avm_read_o          => hr_fd_read,
         m_avm_address_o       => hr_fd_address,
         m_avm_writedata_o     => hr_fd_writedata,
         m_avm_byteenable_o    => hr_fd_byteenable,
         m_avm_burstcount_o    => hr_fd_burstcount,
         m_avm_readdata_i      => hr_fd_readdata,
         m_avm_readdatavalid_i => hr_fd_readdatavalid
      ); -- i_avm_fifo_fdbuf


end architecture synthesis;

