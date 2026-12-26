# End-to-End Hardware-Software Co-Simulation (Formal RV32 BIOS + MiniC Showcase App)
# Usage:
#   vivado.bat -mode batch -nolog -nojournal -source scripts/sim_c_app.tcl
set root [file normalize [file join [file dirname [info script]] ..]]
set proj_root [file normalize [file join $root ..]]
set minic_dir [file join $proj_root minic]
set build_dir [file join $root build]
file mkdir $build_dir
cd $build_dir

set minic_exe [file join $minic_dir bin minic.exe]
set ports_txt [file join $minic_dir docs ports_minisys_rv.txt]
set app_mc    [file join $minic_dir examples minisys_showcase_app.mc]
set prgm_coe  [file join $build_dir showcase_prgm.coe]
set dmem_coe  [file join $build_dir showcase_dmem.coe]

puts "=== \[1/4\] Compiling MiniC Showcase App with Formal RV32 BIOS (--opt --rvc) ==="
exec $minic_exe --ports=$ports_txt --opt --emit-coe --prgmip32=$prgm_coe --dmem32=$dmem_coe $app_mc >@stdout 2>@stderr

proc coe_to_hex {coe_path hex_path} {
  set fp [open $coe_path r]
  set raw [read $fp]
  close $fp
  if {![regexp -nocase {memory_initialization_vector\s*=\s*(.*)$} $raw -> vec]} {
    error "Malformed COE file: $coe_path"
  }
  set out [open $hex_path w]
  foreach tok [regexp -all -inline {[0-9A-Fa-f]{8}} $vec] {
    puts $out $tok
  }
  close $out
}

coe_to_hex $prgm_coe [file join $build_dir showcase_imem.hex]
coe_to_hex $dmem_coe [file join $build_dir showcase_dmem.hex]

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
lappend rtl_files [file join $root tb tb_minisys_c_app.sv]

puts "=== \[2/4\] Compiling SystemVerilog RTL & Co-Sim Testbench with xvlog ==="
exec $xvlog_bin --sv {*}$rtl_files >@stdout 2>@stderr

puts "=== \[3/4\] Elaborating tb_minisys_c_app with xelab ==="
exec $xelab_bin tb_minisys_c_app -s c_app_sim_snap -debug off >@stdout 2>@stderr

puts "=== \[4/4\] Running BIOS + MiniC Showcase Co-Simulation in xsim ==="
exec $xsim_bin c_app_sim_snap -R -onfinish quit >@stdout 2>@stderr
