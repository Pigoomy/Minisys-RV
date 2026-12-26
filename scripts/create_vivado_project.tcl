# Create a standard Vivado GUI project (.xpr) for Minisys-RV SoC
# Usage:
#   vivado.bat -mode batch -nolog -nojournal -source scripts/create_vivado_project.tcl

set part "xc7a100tfgg484-1"

# Resolve script root lexically from [pwd] + [info script] without calling
# [file normalize], which on Windows dereferences NTFS junctions back to
# non-ASCII target paths.
proc lexical_clean_path {p} {
  set p [string map {"\\" "/"} $p]
  if {[file pathtype $p] ne "absolute"} {
    set p "[string map {"\\" "/"} [pwd]]/$p"
  }
  set out {}
  foreach seg [split $p "/"] {
    if {$seg eq "" || $seg eq "."} {
      if {[llength $out] == 0} { lappend out $seg }
    } elseif {$seg eq ".."} {
      if {[llength $out] > 1} { set out [lrange $out 0 end-1] }
    } else {
      lappend out $seg
    }
  }
  return [join $out "/"]
}

set root [lexical_clean_path "[file dirname [info script]]/.."]
set proj_dir "$root/vivado_project"

create_project -force minisys_rv $proj_dir -part $part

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
add_files -norecurse $rtl_files
add_files -fileset constrs_1 -norecurse "$root/constraints/minisys_rv.xdc"
add_files -fileset sim_1 -norecurse "$root/tb/tb_minisys_rv_soc.sv"

# Add firmware memory files so Vivado GUI Behavioral Simulation & Synthesis work out-of-the-box
set boot_hex_files {}
foreach hf {fw_boot_imem.hex fw_boot_dmem.hex} {
  if {[file exists "$root/build/$hf"]} {
    lappend boot_hex_files "$root/build/$hf"
  }
}
if {[llength $boot_hex_files] > 0} {
  add_files -fileset sources_1 -norecurse $boot_hex_files
  set_property file_type {Memory Initialization Files} [get_files -of_objects [get_filesets sources_1] *.hex]
  set_property generic {IMEM_INIT_FILE=fw_boot_imem.hex DMEM_INIT_FILE=fw_boot_dmem.hex} [get_filesets sources_1]
}

set sim_hex_files {}
foreach hf {fw_sim_imem.hex fw_sim_dmem.hex fw_uart_imem.hex} {
  if {[file exists "$root/build/$hf"]} {
    lappend sim_hex_files "$root/build/$hf"
  }
}
if {[llength $sim_hex_files] > 0} {
  add_files -fileset sim_1 -norecurse $sim_hex_files
  set_property file_type {Memory Initialization Files} [get_files -of_objects [get_filesets sim_1] *.hex]
}

set_property top minisys_rv_top [get_filesets sources_1]
set_property top tb_minisys_rv_soc [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {2ms} -objects [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "VIVADO_PROJECT_CREATED: $proj_dir/minisys_rv.xpr"
close_project

# Re-open project and run RTL elaboration check to verify GUI readiness
open_project "$proj_dir/minisys_rv.xpr"
puts "OPENED_PROJECT_DIR: [get_property DIRECTORY [current_project]]"
puts "TOP_MODULE: [get_property TOP [get_filesets sources_1]]"
puts "SIM_TOP_MODULE: [get_property TOP [get_filesets sim_1]]"
synth_design -rtl -name rtl_1
puts "RTL_ELABORATION_OK: [llength [get_cells -hierarchical]] hierarchical cells elaborated"
close_design
close_project
