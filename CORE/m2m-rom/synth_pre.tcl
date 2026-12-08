set cur_dir [exec pwd]
# ../../CORE/CORE-R3.runs/synth_1/

cd ../../../CORE/m2m-rom/
exec ./make_rom.sh <@stdin >@stdout 2>@stderr
cd $cur_dir

# Rastan: the Jotego modules load these files with $readmem using bare file names, which
# Vivado resolves relative to the synthesis run directory. Copy them there.
set core_dir ../../../CORE
foreach f [list \
    $core_dir/jotego/fx68k/hdl/microrom.mem \
    $core_dir/jotego/fx68k/hdl/nanorom.mem \
    $core_dir/jotego/rastan/hdl/fir_192k_4k.hex \
    $core_dir/jotego/rastan/hdl/jt060dca_lo.hex \
    $core_dir/jotego/rastan/hdl/jt060dca_hi.hex \
    $core_dir/jotego/rastan/hdl/jtframe_game_ports.inc \
    $core_dir/jotego/rastan/hdl/jtframe_common_ports.inc \
    $core_dir/jotego/rastan/hdl/mem_ports.inc ] {
    file copy -force $f $cur_dir
}
