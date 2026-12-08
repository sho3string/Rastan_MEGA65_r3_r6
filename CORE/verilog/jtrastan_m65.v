/*  MEGA65 wrapper for Jotego's jtrastan_game (Rastan / Operation Wolf / Rainbow Islands)

    This is the MEGA65 counterpart of the jtrastan_game_sdram.v file that JTFRAME
    generates from cores/rastan/cfg/mem.yaml for MiSTer. It instantiates the game
    together with the RAMs that mem.yaml puts in BRAM or SDRAM, generates the
    clock enables, and exposes the ROM buses so that main.vhd can serve them from
    BRAM (graphics) or HyperRAM (CPU code and samples).

    Clock: clk is 53.391304 MHz (JTFRAME's jtframe_pll6671 gives 53.391632 MHz).
    The pixel clock is clk/8 = 6.674 MHz, as with JTFRAME_PXLCLK=6.

    ROM buses follow the JTFRAME conventions: the game raises *_cs with a stable
    address and waits for *_ok. *_ok must only be high while the data belongs to
    the current address.

    SPDX-License-Identifier: GPL-3.0-or-later
*/

module jtrastan_m65(
    input             rst,
    input             clk,

    // Video
    output reg        pxl_cen,
    output reg        pxl2_cen,
    output     [ 4:0] red,
    output     [ 4:0] green,
    output     [ 4:0] blue,
    output            LHBL,
    output            LVBL,
    output            HS,
    output            VS,

    // Audio
    output signed [15:0] snd_left,
    output signed [15:0] snd_right,

    // Cabinet inputs, all active low like in JTFRAME
    input      [ 1:0] cab_1p,      // start buttons
    input      [ 1:0] coin,
    input      [ 5:0] joystick1,   // {b2,b1,up,down,left,right}
    input      [ 5:0] joystick2,
    input             service,
    input             tilt,
    input             dip_test,
    input             dip_pause,
    input      [15:0] dipsw,       // {DSWB, DSWA} as read by the CPU
    output            dip_flip,
    input      [ 8:0] gun_x,       // Operation Wolf light gun
    input      [ 8:0] gun_y,

    // Main CPU ROM (16-bit words)
    output     [18:1] main_addr,
    output            main_cs,
    input      [15:0] main_data,
    input             main_ok,

    // Sound CPU ROM
    output     [15:0] snd_addr,
    output            snd_cs,
    input      [ 7:0] snd_data,
    input             snd_ok,

    // ADPCM ROMs (both channels read the same samples)
    output     [18:0] pcm0_addr,
    output            pcm0_cs,
    input      [ 7:0] pcm0_data,
    input             pcm0_ok,
    output     [18:0] pcm1_addr,
    output            pcm1_cs,
    input      [ 7:0] pcm1_data,
    input             pcm1_ok,

    // PC080SN tile ROM, two layers
    output     [19:2] scr0rom_addr,
    output            scr0rom_cs,
    input      [31:0] scr0rom_data,
    input             scr0rom_ok,
    output     [19:2] scr1rom_addr,
    output            scr1rom_cs,
    input      [31:0] scr1rom_data,
    input             scr1rom_ok,

    // PC090OJ sprite ROM
    output     [19:2] orom_addr,
    output            orom_cs,
    input      [31:0] orom_data,
    input             orom_ok
);

// ---------------------------------------------------------------------------
// Pixel clock enables: JTFRAME_PXLCLK=6 -> pxl2_cen = clk/4, pxl_cen = clk/8
// ---------------------------------------------------------------------------
reg [2:0] pxl_cnt = 0;

always @(posedge clk) begin
    pxl_cnt  <= pxl_cnt + 3'd1;
    pxl2_cen <= pxl_cnt[1:0] == 2'd3;
    pxl_cen  <= pxl_cnt      == 3'd7;
end

// ---------------------------------------------------------------------------
// Sound clock enables (same ratios JTFRAME derives from mem.yaml)
// ---------------------------------------------------------------------------
wire fm_cen, pcm_cen, fir_cen, cchip_cen;

// 4 MHz
jtframe_gated_cen #(.W(1),.NUM(2653),.DEN(35412),.MFREQ(53391)) u_cen_fm(
    .rst( rst ), .clk( clk ), .busy( 1'b0 ), .cen( fm_cen ), .fave(), .fworst()
);
// 384 kHz
jtframe_gated_cen #(.W(1),.NUM(393),.DEN(54643),.MFREQ(53391)) u_cen_pcm(
    .rst( rst ), .clk( clk ), .busy( 1'b0 ), .cen( pcm_cen ), .fave(), .fworst()
);
// 192 kHz
jtframe_gated_cen #(.W(1),.NUM(86),.DEN(23915),.MFREQ(53391)) u_cen_fir(
    .rst( rst ), .clk( clk ), .busy( 1'b0 ), .cen( fir_cen ), .fave(), .fworst()
);
// 12 MHz
jtframe_gated_cen #(.W(1),.NUM(2653),.DEN(11804),.MFREQ(53391)) u_cen_cchip(
    .rst( rst ), .clk( clk ), .busy( 1'b0 ), .cen( cchip_cen ), .fave(), .fworst()
);

// ---------------------------------------------------------------------------
// Signals between the game and its RAMs
// ---------------------------------------------------------------------------
wire [31:0] scrram_dout, vram_cpu_din, vram_cpu_dout;
wire [15:2] vram_cpu_addr, vram_vid_addr;
wire [ 3:0] vram_we;
wire [12:1] objram_addr;
wire [15:0] objram_dout, objram2main_data;
wire [ 1:0] objram_we;
wire [11:1] palram_addr;
wire [15:0] palram_dout, palram_video_data;
wire [ 1:0] palram_we;
wire [15:0] main_dout;
wire        xram_cs;
wire [11:0] cchip_mask_addr;
wire [12:0] cchip_eprom_addr;

wire [17:1] ram_addr;
wire [15:0] ram_data;
wire        ram_we;
wire [ 1:0] ram_dsn;
reg         ram_ok;

wire [ 5:0] joy_unused = 6'h3f;

jtrastan_game u_game(
    .rst            ( rst           ),
    .clk            ( clk           ),
    .rst24          ( rst           ),
    .clk24          ( clk           ),
    .rst96          ( rst           ),
    .clk96          ( clk           ),
    .pxl2_cen       ( pxl2_cen      ),
    .pxl_cen        ( pxl_cen       ),
    .red            ( red           ),
    .green          ( green         ),
    .blue           ( blue          ),
    .LHBL           ( LHBL          ),
    .LVBL           ( LVBL          ),
    .HS             ( HS            ),
    .VS             ( VS            ),
    // cabinet I/O
    .cab_1p         ( { 2'b11, cab_1p } ),
    .coin           ( { 2'b11, coin   } ),
    .joystick1      ( joystick1     ),
    .joystick2      ( joystick2     ),
    .joystick3      ( joy_unused    ),
    .joystick4      ( joy_unused    ),
    .gun_1p_x       ( gun_x         ),
    .gun_1p_y       ( gun_y         ),
    .gun_2p_x       ( 9'd0          ),
    .gun_2p_y       ( 9'd0          ),
    .dial_x         ( 2'd0          ),
    .dial_y         ( 2'd0          ),
    .joyana_l1      ( 16'd0         ),
    .joyana_l2      ( 16'd0         ),
    .joyana_l3      ( 16'd0         ),
    .joyana_l4      ( 16'd0         ),
    .joyana_r1      ( 16'd0         ),
    .joyana_r2      ( 16'd0         ),
    .joyana_r3      ( 16'd0         ),
    .joyana_r4      ( 16'd0         ),
    // Sound
    .snd_en         ( 6'h3f         ),
    .snd_vol        ( 8'hff         ),
    .snd_left       ( snd_left      ),
    .snd_right      ( snd_right     ),
    .sample         (               ),
    .fm_cen         ( fm_cen        ),
    .pcm_cen        ( pcm_cen       ),
    .fir_cen        ( fir_cen       ),
    .cchip_cen      ( cchip_cen     ),
    // DIP switches
    .status         ( 32'd0         ),
    .dipsw          ( { 16'hffff, dipsw } ),
    .service        ( service       ),
    .tilt           ( tilt          ),
    .dip_pause      ( dip_pause     ),
    .dip_flip       ( dip_flip      ),
    .dip_test       ( dip_test      ),
    .dip_fxlevel    ( 2'd0          ),
    // RAM ports declared in mem.yaml
    .scrram_dout      ( scrram_dout      ),
    .vram_cpu_din     ( vram_cpu_din     ),
    .vram_cpu_dout    ( vram_cpu_dout    ),
    .objram_we        ( objram_we        ),
    .palram_video_data( palram_video_data),
    .main_dout        ( main_dout        ),
    .vram_we          ( vram_we          ),
    .objram_dout      ( objram_dout      ),
    .cchip_mask_addr  ( cchip_mask_addr  ),
    .cchip_eprom_addr ( cchip_eprom_addr ),
    .vram_cpu_addr    ( vram_cpu_addr    ),
    .objram_addr      ( objram_addr      ),
    .objram2main_data ( objram2main_data ),
    .palram_dout      ( palram_dout      ),
    .palram_addr      ( palram_addr      ),
    .vram_vid_addr    ( vram_vid_addr    ),
    .palram_we        ( palram_we        ),
    .xram_cs          ( xram_cs          ),
    // The C-chip PROMs are only used by Operation Wolf and Rainbow Islands
    .cchip_mask_data  ( 8'd0             ),
    .cchip_eprom_data ( 8'd0             ),
    // Work RAM (SDRAM on MiSTer, BRAM here)
    .ram_addr       ( ram_addr      ),
    .ram_ok         ( ram_ok        ),
    .ram_data       ( ram_data      ),
    .ram_we         ( ram_we        ),
    .ram_dsn        ( ram_dsn       ),
    // ROMs
    .main_addr      ( main_addr     ),
    .main_cs        ( main_cs       ),
    .main_ok        ( main_ok       ),
    .main_data      ( main_data     ),
    .snd_addr       ( snd_addr      ),
    .snd_cs         ( snd_cs        ),
    .snd_ok         ( snd_ok        ),
    .snd_data       ( snd_data      ),
    .pcm0_addr      ( pcm0_addr     ),
    .pcm0_cs        ( pcm0_cs       ),
    .pcm0_ok        ( pcm0_ok       ),
    .pcm0_data      ( pcm0_data     ),
    .pcm1_addr      ( pcm1_addr     ),
    .pcm1_cs        ( pcm1_cs       ),
    .pcm1_ok        ( pcm1_ok       ),
    .pcm1_data      ( pcm1_data     ),
    .scr0rom_addr   ( scr0rom_addr  ),
    .scr0rom_cs     ( scr0rom_cs    ),
    .scr0rom_ok     ( scr0rom_ok    ),
    .scr0rom_data   ( scr0rom_data  ),
    .scr1rom_addr   ( scr1rom_addr  ),
    .scr1rom_cs     ( scr1rom_cs    ),
    .scr1rom_ok     ( scr1rom_ok    ),
    .scr1rom_data   ( scr1rom_data  ),
    .orom_addr      ( orom_addr     ),
    .orom_cs        ( orom_cs       ),
    .orom_ok        ( orom_ok       ),
    .orom_data      ( orom_data     ),
    // Download interface: unused, the game type comes from jtrastan_header.v
    .ioctl_addr     ( 26'd0         ),
    .prog_addr      ( 22'd0         ),
    .prog_data      ( 8'd0          ),
    .prog_we        ( 1'b0          ),
    .prog_ba        ( 2'd0          ),
    .prom_we        ( 1'b0          ),
    .header         ( 1'b0          ),
    .ioctl_din      (               ),
    .ioctl_dout     ( 8'd0          ),
    .ioctl_wr       ( 1'b0          ),
    .ioctl_ram      ( 1'b0          ),
    .ioctl_cart     ( 1'b0          ),
    // Debug
    .debug_bus      ( 8'd0          ),
    .debug_view     (               ),
    .gfx_en         ( 4'hf          )
);

// ---------------------------------------------------------------------------
// RAMs that mem.yaml places in BRAM
// ---------------------------------------------------------------------------

// Scroll RAM (PC080SN): 16k x 32
jtframe_dual_ram32 #(.AW(16)) u_scrram(
    .clk0   ( clk           ),
    .data0  ( 32'h0         ),
    .addr0  ( vram_vid_addr ),
    .we0    ( 4'd0          ),
    .q0     ( scrram_dout   ),
    .clk1   ( clk           ),
    .data1  ( vram_cpu_din  ),
    .addr1  ( vram_cpu_addr ),
    .we1    ( vram_we       ),
    .q1     ( vram_cpu_dout )
);

// Object RAM (PC090OJ): 4k x 16
jtframe_dual_ram16 #(.AW(12)) u_objram(
    .clk0   ( clk              ),
    .data0  ( 16'h0            ),
    .addr0  ( objram_addr      ),
    .we0    ( 2'd0             ),
    .q0     ( objram_dout      ),
    .clk1   ( clk              ),
    .data1  ( main_dout        ),
    .addr1  ( main_addr[12:1]  ),
    .we1    ( objram_we        ),
    .q1     ( objram2main_data )
);

// Palette RAM: 2k x 16
jtframe_dual_ram16 #(.AW(11)) u_palram(
    .clk0   ( clk               ),
    .data0  ( main_dout         ),
    .addr0  ( main_addr[11:1]   ),
    .we0    ( palram_we         ),
    .q0     ( palram_dout       ),
    .clk1   ( clk               ),
    .data1  ( 16'd0             ),
    .addr1  ( palram_addr       ),
    .we1    ( 2'd0              ),
    .q1     ( palram_video_data )
);

// ---------------------------------------------------------------------------
// 68000 work RAM: mem.yaml puts it in SDRAM, here it is a 16k x 16 BRAM
// (Rastan uses 8k words, Operation Wolf 16k words).
// ram_addr[17]=1 selects the scroll RAM mirror that only exists in the
// RASTAN_SCRRAM_SDRAM build. The game reads the scroll RAM from u_scrram,
// so writes to that range must not land in the work RAM.
// ---------------------------------------------------------------------------
wire        wram_sel = ram_addr[17:15] == 3'd0;
wire [ 1:0] wram_we  = (ram_we && wram_sel) ? ~ram_dsn : 2'b00;
reg  [17:1] ram_addr_l;
reg         ram_cs_l;

jtframe_ram16 #(.AW(14)) u_wram(
    .clk    ( clk             ),
    .data   ( main_dout       ),
    .addr   ( ram_addr[14:1]  ),
    .we     ( wram_we         ),
    .q      ( ram_data        )
);

// One cycle latency: the data is valid once the address has been stable for
// one clock edge.
always @(posedge clk) begin
    ram_addr_l <= ram_addr;
    ram_cs_l   <= xram_cs;
end

always @(*) ram_ok = xram_cs && ram_cs_l && ram_addr == ram_addr_l;

endmodule
