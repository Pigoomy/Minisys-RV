# Run Vivado 2026.1 xsim SoC verification in batch mode:
#   vivado.bat -mode batch -nolog -nojournal -source scripts/sim_soc.tcl
set root [file normalize [file join [file dirname [info script]] ..]]
set build_dir [file join $root build]
file mkdir $build_dir
cd $build_dir

puts "=== \[0/3\] Generating SoC Unit-Test Firmware (fw_sim_*.hex) ==="
exec python [file join $root scripts gen_soc_test_fw.py] >@stdout 2>@stderr

set vivado_bin [file join $::env(XILINX_VIVADO) bin]
set xvlog_bin  [file join $vivado_bin xvlog.bat]
set xelab_bin  [file join $vivado_bin xelab.bat]
set xsim_bin   [file join $vivado_bin xsim.bat]

set fp [open [file join $root rtl files.f] r]
set lines [split [string trim [read $fp]] "\n"]
close $fp

set rtl_files {}
foreach line $lines {
  set clean [string trim $line]
  if {$clean ne ""} {
    lappend rtl_files [file join $root $clean]
  }
}
lappend rtl_files [file join $root tb tb_minisys_rv_soc.sv]

puts "=== \[1/3\] Compiling SystemVerilog RTL & Testbench with xvlog ==="
exec $xvlog_bin --sv {*}$rtl_files >@stdout 2>@stderr

puts "=== \[2/3\] Elaborating tb_minisys_rv_soc with xelab ==="
exec $xelab_bin tb_minisys_rv_soc -s soc_sim_snap -debug off >@stdout 2>@stderr

puts "=== \[3/3\] Running SoC Simulation with xsim ==="
exec $xsim_bin soc_sim_snap -R -onfinish quit >@stdout 2>@stderr
