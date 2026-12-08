`ifdef JTFRAME_SRAM
    output    [16:0]  sram_addr,
    output    [15:0]  sram_din,
    input     [15:0]  sram_dout,
    output            sram_wen,
    output    [ 1:0]  sram_dsn,
    input             sram_ok,
`endif
    input fm_cen, // 3999999 = 53391632*2653/35412 Hz 
    input pcm_cen, // 383999 = 53391632*393/54643 Hz 
    input fir_cen, // 192000 = 53391632*86/23915 Hz 
    input cchip_cen, // 11999999 = 53391632*2653/11804 Hz 

    // Audio channels
    
    // Sound output
`ifndef JTFRAME_STEREO
    output  signed [15:0] snd,
`else
    output  signed [15:0] snd_left, snd_right,
`endif
    output          sample,

    // Memory ports
`ifdef JTFRAME_SDRAM_XL
    input   [23:0]  prog_addr,
`elsif JTFRAME_SDRAM_LARGE
    input   [22:0]  prog_addr,
`else
    input   [21:0]  prog_addr,
`endif
    input   [ 7:0]  prog_data,
    input           prog_we,
    input   [ 1:0]  prog_ba,
`ifdef JTFRAME_SDRAM_XL
    input   [26:0]  ioctl_addr,
`else
    input   [25:0]  ioctl_addr,
`endif
    input           prom_we,
`ifdef JTFRAME_HEADER
    input           header,
`endif
`ifdef JTFRAME_IOCTL_RD
    input           ioctl_wr,
    output   [ 7:0] ioctl_din,
    input    [ 7:0] ioctl_dout, `endif
    input           ioctl_ram,
    input           ioctl_cart,
    // Explicit ports
    input   [31:0] scrram_dout,
    output   [31:0] vram_cpu_din,
    input   [31:0] vram_cpu_dout,
    output   [1:0] objram_we,
    input   [15:0] palram_video_data,
    output   [15:0] main_dout,
    output   [3:0] vram_we,
    input   [15:0] objram_dout,
    output   [11:0] cchip_mask_addr,
    output   [12:0] cchip_eprom_addr,
    output   [15:2] vram_cpu_addr,
    output   [12:1] objram_addr,
    input   [15:0] objram2main_data,
    input   [15:0] palram_dout,
    output   [11:1] palram_addr,
    output   [15:2] vram_vid_addr,
    output   [1:0] palram_we,
    output    xram_cs,
    input   [7:0] cchip_mask_data,
    input   [7:0] cchip_eprom_data,
    // Buses to BRAM

    
    
    
    
    
    // Buses to SDRAM
    input    [15:0] ram_data,
    output   [17:1] ram_addr,
    output          ram_we,
    output   [ 1:0] ram_dsn,
    input           ram_ok,

    input    [15:0] main_data,
    output          main_cs,
    output   [18:1] main_addr,
    input           main_ok,

    input    [ 7:0] snd_data,
    output          snd_cs,
    output   [15:0] snd_addr,
    input           snd_ok,

    input    [ 7:0] pcm0_data,
    output          pcm0_cs,
    output   [18:0] pcm0_addr,
    input           pcm0_ok,

    input    [ 7:0] pcm1_data,
    output          pcm1_cs,
    output   [18:0] pcm1_addr,
    input           pcm1_ok,

    input    [31:0] scr0rom_data,
    output          scr0rom_cs,
    output   [19:2] scr0rom_addr,
    input           scr0rom_ok,

    input    [31:0] scr1rom_data,
    output          scr1rom_cs,
    output   [19:2] scr1rom_addr,
    input           scr1rom_ok,

    input    [31:0] orom_data,
    output          orom_cs,
    output   [19:2] orom_addr,
    input           orom_ok
