#!/bin/bash
# Verilator model of CORE/verilog/jtrastan_m65.v (the game plus its RAMs) with a
# C++ testbench that serves the ROM buses from the MEGA65 ROM files and writes
# frames as PPM images. The CPU/sound ROMs go through a model of hr_rom_cache.vhd
# (per-client 8 x 16-byte line caches, 25..90 cycle miss latency).
#
#   ./build.sh
#   cd run && ../obj_dir/Vjtrastan_m65 <rom folder> <frames> <dump every n frames> [coin frame]
#
# Tested with Verilator 5.030. T80s.v is JTFRAME's Verilog Z80 for simulation;
# the Vivado projects use the VHDL T80.
set -e
cd "$(dirname "$0")"
P=../../CORE
FILES=$(find $P/jotego $P/verilog \( -name "*.v" -o -name "*.sv" \) | grep -v IKA87AD_mnemonics | sort)
DEFS="+define+JTFRAME_COLORW=5 +define+JTFRAME_HEADER=8 +define+JTFRAME_IOCTL_RD=77857 +define+JTFRAME_LIGHTGUN +define+JTFRAME_STEREO +define+JTFRAME_MEMGEN +define+JTFRAME_MCLK=53391304 +define+JTFRAME_PXLCLK=6 +define+JTFRAME_BUTTONS=2 +define+JTFRAME_SIGNED_SND +define+JTFRAME_WIDTH=320 +define+JTFRAME_HEIGHT=240 +define+SIMULATION"
WAIVE="-Wno-fatal -Wno-WIDTH -Wno-UNUSED -Wno-DECLFILENAME -Wno-CASEINCOMPLETE -Wno-TIMESCALEMOD -Wno-PINCONNECTEMPTY -Wno-MODDUP -Wno-BLKANDNBLK -Wno-MULTIDRIVEN -Wno-UNOPTFLAT -Wno-INITIALDLY -Wno-ALWCOMBORDER -Wno-PINMISSING -Wno-COMBDLY -Wno-LATCH -Wno-IMPLICIT"
verilator --cc --exe --build -j 2 -O2 --top-module jtrastan_m65 $WAIVE $DEFS -CFLAGS -O2 \
  $(find $P/jotego -type d | sed 's/^/+incdir+/') \
  $P/jotego/jttc0030cmd/hdl/IKA87AD_mnemonics.sv $FILES T80s.v tb.cpp
mkdir -p run
cp $P/jotego/fx68k/hdl/*.mem $P/jotego/rastan/hdl/*.hex run/
