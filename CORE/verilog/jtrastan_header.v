/*  MEGA65 version of jtrastan_header.v

    On MiSTer, `jtframe mra` generates this module from the [header] section of
    cores/rastan/cfg/mame2mra.toml and the MRA file streams the header bytes at
    load time. On the MEGA65 each game gets its own bitstream, so the header
    bytes are constants set with the Verilog defines M65_HDR0..M65_HDR2
    (Vivado project defines). Constant outputs let synthesis remove the logic
    of the boards that the bitstream does not use (C-chip, Operation Wolf
    sound mixer, ...).

    Byte 0: bit 0 rastan, bit 1 opwolf, bit 2 rbisland, bit 3 cchip
    Byte 1: light-gun X offset (signed)
    Byte 2: light-gun Y offset (signed)

    Defaults: Rastan.

    SPDX-License-Identifier: GPL-3.0-or-later
*/

`ifndef M65_HDR0
`define M65_HDR0 8'h01
`endif
`ifndef M65_HDR1
`define M65_HDR1 8'h00
`endif
`ifndef M65_HDR2
`define M65_HDR2 8'h00
`endif

module jtrastan_header(
    input            clk,
                     header, prog_we,
    output           rastan,
    output           opwolf,
    output           rbisland,
    output           cchip,
    output     [7:0] gun_xoff8,
    output     [7:0] gun_yoff8,
    input      [2:0] prog_addr,
    input      [7:0] prog_data
);

localparam [7:0] HDR0 = `M65_HDR0,
                 HDR1 = `M65_HDR1,
                 HDR2 = `M65_HDR2;

assign rastan    = HDR0[0];
assign opwolf    = HDR0[1];
assign rbisland  = HDR0[2];
assign cchip     = HDR0[3];
assign gun_xoff8 = HDR1;
assign gun_yoff8 = HDR2;

endmodule
