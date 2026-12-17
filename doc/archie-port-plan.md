# ArchieMEGA65 port plan

Target: MEGA65 R3 (`CORE/CORE-R3.xpr`). Framework: MiSTer2MEGA65 V2.0.1.
Core: `CORE/Archie_MiSTer` (git submodule of MiSTer-devel/Archie_MiSTer).

## Intel-only parts to replace

| File | Intel part | Xilinx replacement |
|---|---|---|
| `rtl/pll.v`, `rtl/pll/*` | `altera_pll` (50 MHz in -> 126 MHz mem, 42 MHz CPU) | MMCME2_ADV in `CORE/vhdl/clk.vhd` (100 MHz in) |
| `rtl/video_pll.v`, `video_pll_profile.v`, `pll_cfg` in `Archie.sv` | `altera_pll` + live reconfiguration (VIDC pixel clock families: 24 / 25.175 / 36 MHz, 96 MHz for mode 23) | Fixed MMCM outputs + BUFGMUX switch, or MMCM DRP reconfiguration |
| `rtl/sdram.v` | `altddio_out` + SDRAM controller | Drop. Bridge the Wishbone RAM bus to M2M HyperRAM (Avalon) |
| `rtl/bram.vhd` | `altsyncram` | Inferred dual-port BRAM |
| `rtl/amber/sram_byte_en.v`, `sram_line_en.v` | `altsyncram` (CPU cache) | Inferred BRAM with byte enables |
| `Archie.sv` `dpram_dif ... cmos.mif` | MiSTer `sys` dual-port RAM with `.mif` init | Inferred BRAM, init from `.hex`/`.mem` |
| `vidc_async_fifo.v`, `vidc_command_fifo.v`, `archimedes_top.v` | `altera_attribute` synchroniser hints | Harmless in Vivado; add `ASYNC_REG` attributes |

Everything else (Amber CPU, MEMC, IOC, VIDC, FDC 1772, IDE) is plain Verilog/SystemVerilog.

## MiSTer ARM/Linux services to replace

| MiSTer service | Where | M2M replacement |
|---|---|---|
| Keyboard (ARM emulates Archimedes keyboard controller over `hps_ext`, cmds 0x04/0x05) | `rtl/hps_ext.v` | New FPGA keyboard controller: MEGA65 matrix -> Archimedes KART protocol |
| IDE hard disks (ARM-side, cmds 0x61-0x63) | `rtl/hps_ext.v`, `ide.v` | Phase 2: QNICE-side IDE handler or vdrive-based sector access |
| Floppy `.adf` (819200 bytes), 2 drives | `sd_lba` / `sd_rd` via `hps_io` | M2M virtual drives (`vdrives.vhd`), `C_VDNUM = 2` |
| RISC OS ROM load (`riscos.rom`, ioctl index 0) | `ioctl_*` | M2M CRTROM loader, mandatory ROM at `/archie/riscos.rom` |
| CMOS load/save (`cmos.dat`, ioctl index 3) | `ioctl_*`, `cmos_cnt` | CRTROM loader + save-on-change via QNICE |
| RTC from Linux | `hps_io` RTC | `main_rtc_i` from the MEGA65 RTC |
| Mouse (PS/2 via ARM) | `hps_io` | MEGA65 1351 mouse port -> quadrature |
| OSD menu (`CONF_STR`) | `Archie.sv` | `CORE/vhdl/config.vhd` |
| Video scaling / HDMI | MiSTer `sys` | M2M `av_pipeline` + ascal |

## Phases

1. Skeleton + clocks + inferred RAMs. First Vivado build (expect errors).
2. HyperRAM bridge + ROM loader. Goal: RISC OS boots to the desktop, no keyboard.
3. Keyboard + mouse. Goal: usable desktop.
4. Floppy drives. Goal: games load from `.adf`.
5. CMOS save, RTC, menu polish.
6. Hard disks (`.hdf`).
7. Release `.cor` for R3.

## SD card layout

```
/archie/riscos.rom    (your own ROM, not in this repo)
/archie/archiecfg     (menu settings)
/archie/archiecmos    (CMOS RAM, 256 bytes)
/archie/*.adf
```

## Design decisions

### Clocks (done: `CORE/vhdl/clk.vhd`)
One MMCM, 100 MHz in, /5 then x42 = 840 MHz VCO:
- 42 MHz system clock (`CLKOUT1`, /20), exactly the MiSTer `CLKSYS`.
- 96 MHz video clock (`CLKOUT0`, /8.75; fractional dividers must be multiples of 0.125).

The MiSTer core changes its video PLL per VIDC mode (24 / 25.175 / 36 MHz families, 96 MHz for mode 23).
Instead we run one fixed 96 MHz video clock and make each pixel rate with fractional clock
enables. Archie_MiSTer already has this logic (`cepix_60` / `vratio` in `Archie.sv`), so no
live PLL reconfiguration is needed. The M2M scaler (ascal) samples on the clock enable, so
the small pixel jitter does not matter on HDMI.

### Memory budget (MEGA65 R3: 8 MB HyperRAM, no SDRAM)
The MiSTer core uses RAM at 0-4 MB and loads the RISC OS ROM at 4 MB (up to 2 MB), 6 MB in all.
M2M reserves the first 4 MB of HyperRAM for its video scaler buffer (`C_HMAP_M2M`).

First version: **2 MB Archimedes RAM + 2 MB ROM** in the core's 4 MB window (A3000-class,
enough for RISC OS 3 and most games). RAM addresses above 2 MB alias, which is how real
machines with less RAM behave.

Later: if the scaler fits in 2 MB (input resolution up to 800x600, i.e. no mode 23 hi-res mono),
the core window grows to 6 MB and we go to the full 4 MB of RAM.

## Status

- [x] Clocks (42 / 96 MHz) - builds on R3.
- [x] Phase 1/2 wiring: `CORE/rtl/archie_main.v` replaces `Archie.sv`:
  - Wishbone -> 32-bit Avalon bridge that mimics `sdram.v` (4-word wrap bursts on reads).
  - HyperRAM path in `mega65.vhd`: `avm_fifo` (42 -> 100 MHz) + `avm_decrease` (32 -> 16 bit),
    window `C_HMAP_ARCHIE` = 4 MB.
  - RISC OS ROM: framework auto-loads `/archie/riscos.rom` into QNICE device `C_DEV_ARCHIE_ROM`;
    bytes cross clock domains via `qnice2hyperram` + `avm_fifo` and are packed into 32-bit words.
  - Intel RAMs replaced by `CORE/rtl/xilinx_rams.v`; CMOS defaults in `CORE/rtl/archie_cmos.mem`.
  - Video: fixed 96 MHz with fractional pixel enables; h/v blank derived from DE.
  - Simulation smoke test: `CORE/sim/run_tb.sh` (needs iverilog) - CPU runs code from ROM and
    reads/writes RAM through the bridge.
- [ ] Keyboard controller (phase 3) - keyboard input is tied off for now.
- [x] Floppy drives, hard disks.
- [x] CMOS save. [ ] RTC.

Known follow-ups:
- `podule_ide.sv` loaded `rtl/riscdevide_rom.hex` with a Quartus-relative path; now `archie_ide_rom.mem` (in `CORE/rtl`, added to the Vivado projects).
- `fdc1772.sv` has `always begin` with no event list; fine in Quartus, check Vivado's view.

Core changes (kept on branch `mega65` of ssgoodwin1970/Archie_MiSTer):
- `rtl/fdc/fdc1772.sv`: `fdc1772_dpram` rewritten as a 16-bit true dual port RAM with byte
  write on port B. The mixed-width original became 8192 multiply-driven flip-flops in Vivado.

### First hardware test (R3)
RISC OS boots (mouse pointer drawn correctly), but the screen image is mostly noise with the
desktop faintly visible. Likely cause: HyperRAM round trips too slow for continuous video DMA.
Fix: 4-line x 64-byte read cache in the bridge (write-through, coherent), one 16-word HyperRAM
burst per line.
Second test: no change, noise flickers fast every frame -> latency, not bandwidth: each new
64-byte line was still a full HyperRAM round trip on the critical path while VIDC's FIFO only
holds 8 words (~1.3 us of pixels in the desktop mode). Fix: 8-line cache, next-line prefetch on
every read, writes invalidate (single-write-port LUTRAM).
Third test (video frames analysed): noise is made of desktop colours and changes per frame ->
VIDC FIFO underruns. Real cause: MEMC never interrupts a CPU access for DMA, and CPU cache
misses to HyperRAM take >1 us, longer than the 8-word VIDC FIFO lasts. Fix: video DMA FIFO
raised to 64 words (`vidc.v`, mega65 branch of the core).
Fourth test: RISC OS 3 splash box drawn cleanly, desktop turns to noise -> total bandwidth
(screen DMA + CPU + M2M scaler all on HyperRAM). Fix: first 512 KB of Archimedes RAM (the only
area VIDC DMA can address) moved into FPGA block RAM (128 x RAMB36). Also fixed a bridge bug:
IDLE must ignore STB while an ack is still showing (as sdram.v's `~wb_ack` does).
Fifth test (drive LED debug): red during load, briefly green, then yellow = CPU running from
its cache with no bus activity. Most likely RISC OS waiting forever for the keyboard reset
handshake (no keyboard was connected; the MiSTer HPS always answers). Added
`CORE/rtl/archie_kbd.v`: answers HRST/RAK1/RAK2/RQID/RQMP/RQPD (IOC's KBD_OUT_STROBE is a level
held during "transmit", so bytes are taken on its rising edge).

### Working: RISC OS desktop (block-RAM screen memory + keyboard handshake)
Remaining: single garbled frames every few seconds (HDMI scaler starved of HyperRAM?) -> prefetch
switched off (PREFETCH_EN=0), not needed now the screen is in block RAM.

### Keyboard and mouse (archie_kbd.v)
MEGA65 keys map to the Archimedes key of the same name. Special mappings:
| MEGA65 | Archimedes |
|---|---|
| F1 F3 F5 F7 F9 F11 F13 | F1 F2 F3 F4 F5 F6 F7 |
| RUN/STOP | F12 (RISC OS command line) |
| RESTORE | Break |
| INST/DEL | Backspace |
| up arrow | Delete |
| left arrow | ` ~ |
| CLR/HOME | Home |
| = | \ \| |
| @ / * | [ / ] |
| ; | ' |
| MEGA | Menu (middle mouse button, for 2-button mice) |
| HELP | M2M menu (not sent to the Archimedes) |

Mouse: 1351-compatible mouse in port 1 (mouSTer: `mode=mouse`, `type=c1351`).
Left = Select, middle = Menu, right = Adjust (like a real Acorn mouse). MEGA key = Menu.

### HDMI glitches (dropped line pieces near icons/pointer)
HDMI 4:3 50 Hz test: glitches mostly gone -> the M2M scaler is short of HyperRAM bandwidth at
720p. Fix: 128 KB direct-mapped block-RAM cache (2048 x 64-byte lines, index XOR-folded with
the tag) for RAM above 512 KB and the ROM; small LUT cache and prefetch removed. Cursor VIDC
FIFO doubled to 8 words. Test 2 in `CORE/sim/run_tb.sh` exercises the HyperRAM/cache path.

Amiga mouse (mouSTer default mode) is now supported too, detected automatically: quadrature on
the port-1 direction lines (M2M debouncer for port-1 directions shortened from 1 ms to 20 us in
`M2M/vhdl/debouncer.vhd`). Right/middle buttons come from the pot lines (pressed = reading far
from its idle value); left = fire. If Amiga right/middle don't work, MEGA key = Menu.
Boot hang with mouSTer (Amiga mode) plugged in, even on a4ef449 (before any new mouse code):
the idle Amiga lines look like held 1351 buttons. Mouse input is now ignored until ~3 s after
the keyboard reset handshake (RAK2).

Bisect: 0484a05 (cache) boots, 576p clean, 720p almost clean. f98877c (cache + Amiga mouse +
20 us debounce + start-up guard) hangs with or without a mouse. New mouSTer works in 1351
mode, so Amiga support, the debounce change and the guard are reverted (back to cc3d60a's
mouse code: 1351, 3 buttons).
7c973c4 (cache + 3-button 1351) still hangs without any mouse; 0484a05 (no middle button) boots.
=> the port-1 "down" line (middle button) reads "pressed" with nothing plugged in, and RISC OS
waits at start-up while a mouse button is held. Fix: a button is only reported after its line has
been seen released once since reset (tb_archie_kbd_stuck.v).
User finding: runs fine straight after flashing, fails after a power cycle (mouSTer or not) ->
start-up timing, not the mouse. Fixed: HRST now drops queued keyboard replies (stale bytes
could precede the new HRST reply and stall RISC OS). Debug LED colours restored
(purple = stopped before handshake, yellow = after, cyan = running without keyboard).
1dbd91e: boots straight after flashing, hangs (yellow = after keyboard handshake) after every
power cycle -> HyperRAM contents. Archie_MiSTer clears RAM while downloading the ROM; the port
did not. Added: on the first ROM byte, all 2 MB of RAM (block RAM + HyperRAM) are zeroed before
the CPU is released (ERASE_FIRST/ERASE_LAST parameters; simulations check a short range).

### Amiga mouse, second try (after the RAM-clear fix)
693095f boots reliably after power-off, with or without a mouse. A real Amiga mouse moved
on port 1 showed up as the Menu button: its H quadrature line is the "down" pin (1351 middle).
The earlier Amiga support was reverted while the power-off hang (uncleared RAM) and the stuck
middle line were still confusing the bisect, so it is back, with safeguards:
- auto-detect: left/right lines toggling = Amiga mouse (a 1351 never uses them);
- in 1351 mode, middle/right (down/up) must be steady 30 ms before they count, so movement
  before detection never sends Menu/Adjust; buttons are still armed only after a release;
- port-1 direction debounce 50 us (M2M debouncer) so quadrature edges get through;
- Amiga right/middle buttons from the pot lines (far from the idle reading); MEGA key = Menu.
Test: CORE/sim/tb_archie_kbd_amiga.v.
Hardware result (a0e8e76): Amiga mouse moves, both axes reversed -> flipped. Left = Select OK,
MEGA = Menu OK. Right button dead: MEGA65 pot lines have no pull-up and Amiga mice don't either
(see MEGA65 mega65-core mouse_input.vhdl), so it can't be read without a pull-up resistor on
pin 9. NO SCROLL key now = Adjust.

## Floppy drives and the Archimedes menu (stage 1 of disks)
- config.vhd: new menu (25 lines): Floppy 0, Floppy 1, HDMI submenu (default 576p 4:3),
  CRT emulation, zoom, audio filter, About & Help. Line numbers = C_MENU_* in mega65.vhd.
  The settings file /archie/archiecfg must now be 25 bytes (sdcard/archie/archiecfg, all 0xFF).
- M2M vdrives (2 drives) -> archie_sd_bridge.v (QNICE clock, 8-bit) <-> fdc1772 (42 MHz,
  16-bit WIDE). One 512-byte block per request through a 256x16 dual-clock transfer RAM.
  Test: CORE/sim/tb_archie_sd_bridge.v (1 KB sector read + write).
- Mount buffers: QNICE devices C_DEV_ARCHIE_FD0/1, kept in HyperRAM at C_HMAP_FDBUF (bytes
  2..4 MB, 1 MB per drive, two bytes per 16-bit word). ascal uses only buffer 0 (0..2 MB) with
  triple buffering off. qnice2hyperram -> avm_fifo -> avm_arbit shared with the Archie path.
- Firmware hooks: browser shows only folders and .ADF; only 819200-byte images are accepted.
- tools/build.sh now assembles the firmware itself and stops if that fails.
Next: OS ROM choice in the menu; then hard disks straight from the SD card.

## Hard disks straight from the SD card (stage 2 of disks)

MiSTer `.hdf` images are far too big for the HyperRAM, so they stay on the SD card:

- Menu: "Hard disk 0/1" are virtual drives 2 and 3 (`C_VDNUM = 4`). The Shell file browser
  and mount strobes are reused; `PREP_LOAD_IMAGE` sends `.hdf` files to `HDD_PREP`
  (`CORE/m2m-rom/hdd.asm`), which walks the FAT chain once and stores up to 48 contiguous
  cluster runs (extents) per disk, then moves the read pointer to the end of the file so the
  Shell copies nothing.
- Hardware: `CORE/rtl/archie_hdd.v` plays the MiSTer ARM side of `ide.v` (the IDE "management"
  port): it answers IDENTIFY, READ/WRITE (single and multiple), INIT DRIVE PARAMS etc., and asks
  the firmware for one 512-byte sector at a time through device `C_DEV_ARCHIE_HDD` (0x0104).
- Firmware: `CORE_HANDLE_IO` (called from the Shell main loop) maps the image sector to an SD
  block via the extent table and reads/writes that block raw. The FAT32 library shares the SD
  controller buffer, so before each raw access the library's dirty sector is flushed and the
  buffer is marked as owned by nobody.
- Tests: `CORE/sim/tb_archie_hdd.v` (archie_hdd.v + real ide.v, CHS/LBA, multi-sector, errors)
  and `CORE/sim/hddfw` (runs the real hdd.asm in the QNICE emulator on a FAT32 image with an
  8-piece fragmented .hdf; checks every extent boundary, out-of-range sectors, a raw write, and
  that the FAT32 library still reads/writes its own file correctly in between).

### First hardware test of the disks: nothing worked
Floppies did nothing and IDEFS said "Bad drive" (side reset: hang). Fixes:
- `fdc1772.sv` used `fd_any`, `fdn`, `fd_motor`, `step_in/out`, `data_in(_strobe)` before
  declaring them. Tools that don't look ahead make implicit 1-bit nets: the virtual drive got
  no select and no motor, never became ready, and every read stayed busy. Now declared first.
  Test: `CORE/sim/disks/run_fdc.sh` (fdc1772 + archie_sd_bridge + vdrives model, no CPU,
  drive 6x fast): reads track 0 / sector 1 byte for byte. `tb_archie_disks.v` is the same
  with the real CPU but needs ~4 s of simulated time (too slow to be useful).
- `archie_hdd.v`: IDENTIFY now reports the geometry Main_MiSTer's `calc_geometry()` picks
  for a plain .hdf (spt 63/127/255, heads 4..16) instead of 16 heads x 256 sectors, which
  does not fit the 8-bit sector register.
- Drive LED white = the Archie waits for the QNICE firmware (floppy block or HDD sector).
  A flash is normal; white that stays on means the firmware does not serve the request.
- Default CMOS (`CORE/rtl/archie_cmos.mem`): IDEFSDiscs = 1 (logical &71, physical &B1), so
  IDEFS looks for the hard disk without `*Configure`. CMOS is reset to these defaults at
  every power-on (no persistence yet). Monitor type stays Super VGA (VduCMOS &85 = &91):
  VGA would rule out the 800x600 modes 29-31.
- The CMOS checksum inherited from MiSTer's cmos.mif was wrong (RISC OS ValChecksum: seed 1 +
  physical &40..&FF + &10..&3E, at physical &3F). Fixed to &9E, in case RISC OS 3.1 wipes a
  CMOS with a bad checksum at power-on (IDEFSDiscs still read 0 on hardware).
- Drive LED stays white for ~0.4 s after any IDE command, so a single command is visible.
- Hardware test: hard disk (MiSTer .hdf) and both floppies work. IDEFSDiscs default works
  now that the checksum is right.
- Default CMOS now: monitor type 0 (normal, sync auto, VduCMOS &81), mode 15 (WimpMode &C4).
- Open: mode 31 (800x600, 36 MHz) shows static; VGA 256-colour mode (28) jiggles with small
  artefacts. Probably VIDC DMA bandwidth at the higher pixel rates.

## CMOS saved on the SD card

- `CORE/rtl/archie_cmos.v` holds the 256 CMOS bytes (was `cmos_mem` in archie_main.v). Second
  port for QNICE as device `C_DEV_ARCHIE_CMOS` (0x0105), window 0: 0x000-0x0FF bytes,
  0x100 status (bit 0 write busy, bit 1 save request, bit 2 changed), 0x101 write = clear
  "changed", 0x102 reads 0xC305.
- "Changed" is set only when RISC OS writes a different value to a byte at physical 0x10 or
  above (the clock registers 0x00-0x0F do not count). "Save request" = changed and no CMOS
  write for 2^25 clocks (~0.8 s).
- Firmware `CORE/m2m-rom/cmos.asm`: CMOS_LOAD in PREP_START (core still in reset) opens
  `/archie/archiecmos` on CONFIG_DEVH. It must be 256 bytes; first byte 0xFF = keep the built-in
  defaults (the shipped file is all 0xFF). CMOS_HANDLE_IO (CORE_HANDLE_IO) clears "changed",
  writes all 256 bytes back and flushes. Same rules as the settings file: nothing is saved
  without `archiecfg`, after switching SD cards, or while a floppy write cache is dirty.
- Tests: CMOS module unit test (load, readback, change/quiet/clear flags) passes;
  `sim/run_tb.sh` passes with the new module.
- First hardware test: settings survived resets but not a power cycle. Cause: the vdrive
  dirty check (VD_DRV_READ) switches M2M$RAMROM_DEV to the vdrives device and does not switch
  back, so the save read 256 bytes of vdrive registers and wrote them to archiecmos (and the
  "clear changed" write went to the vdrives too, so it saved over and over). At power-on RISC OS
  found a bad checksum and reset the CMOS to its own defaults (IDEFSDiscs 0, no desktop).
  Fix: select the CMOS device again after the check. Also: the loader only loads a file with a
  valid RISC OS checksum, and the saver only writes an image with a valid checksum.
- Firmware test: `CORE/sim/cmosfw/run.sh <qnice-emulator>` (good, bad-checksum and empty file).
