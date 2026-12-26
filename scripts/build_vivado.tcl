# Full Non-Project Vivado 2026.1 Build, Pin/Bank DRC, Timing & Bitstream Script
# Target: Minisys Board (Xilinx Artix-7 xc7a100tfgg484-1)
# Usage:
#   vivado.bat -mode batch -nolog -nojournal -source scripts/build_vivado.tcl
# Optional: pass "-tclargs bit" to also write build/vivado/minisys_rv_top.bit

set part "xc7a100tfgg484-1"
set write_bit [expr {$argc >= 1 && [lindex $argv 0] eq "bit"}]

set orig_root [file normalize [file join [file dirname [info script]] ..]]
set orig_build [file join $orig_root build]
set orig_out [file join $orig_build vivado]
file mkdir $orig_out

# Ensure board power-on BRAM image defaults to Formal BIOS + MiniC Showcase App if available
foreach pair {{showcase_imem.hex fw_boot_imem.hex} {showcase_dmem.hex fw_boot_dmem.hex}} {
  set src_hex [file join $orig_build [lindex $pair 0]]
  set dst_hex [file join $orig_build [lindex $pair 1]]
  if {![file exists $dst_hex] && [file exists $src_hex]} {
    file copy -force $src_hex $dst_hex
  }
}

# Xilinx Vivado synth_design realtime C++ engine fails on Windows paths with
# non-ASCII characters (e.g. Chinese folder names). Automatically stage into a
# pure-ASCII temp directory when needed and copy all outputs back via Tcl.
if {[regexp {[^\x00-\x7F]} $orig_root]} {
  set stage_root [file normalize [file join $::env(TEMP) minisys_rv_vivado_stage]]
  puts "INFO: Non-ASCII path detected; staging Vivado build in pure-ASCII dir: $stage_root"
  file delete -force $stage_root
  file mkdir [file join $stage_root build vivado]
  file copy -force [file join $orig_root rtl] [file join $stage_root rtl]
  file copy -force [file join $orig_root constraints] [file join $stage_root constraints]
  foreach hex_name {fw_boot_imem.hex fw_boot_dmem.hex} {
    if {[file exists [file join $orig_build $hex_name]]} {
      file copy -force [file join $orig_build $hex_name] [file join $stage_root build $hex_name]
    }
  }
  set root $stage_root
} else {
  set root $orig_root
}

set build_dir [file join $root build]
set out_dir [file join $build_dir vivado]
file mkdir $out_dir
cd $build_dir

set fp [open [file join $root rtl files.f] r]
set lines [split [string trim [read $fp]] "\n"]
close $fp

foreach line $lines {
  set clean [string trim $line]
  if {$clean ne ""} {
    read_verilog -sv [file join $root $clean]
  }
}

read_xdc [file join $root constraints minisys_rv.xdc]

puts "=== \[1/4\] Running Synthesis for $part ==="
synth_design -top minisys_rv_top -part $part \
  -generic IMEM_INIT_FILE=fw_boot_imem.hex \
  -generic DMEM_INIT_FILE=fw_boot_dmem.hex
write_checkpoint -force [file join $out_dir post_synth.dcp]
report_utilization -file [file join $out_dir utilization_synth.rpt]

puts "=== \[2/4\] Running Opt & Place ==="
opt_design
place_design

puts "=== \[3/4\] Running Route ==="
route_design
write_checkpoint -force [file join $out_dir post_route.dcp]

puts "=== \[4/4\] Generating Reports & Running Bitstream DRC ==="
report_utilization -file [file join $out_dir utilization_route.rpt]
report_timing_summary -file [file join $out_dir timing_route.rpt]
report_io -file [file join $out_dir io_pinout.rpt]
report_drc -file [file join $out_dir drc_route.rpt]

# Print key metrics directly to stdout for quick verification
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
set brams [llength [get_cells -hierarchical -filter {PRIMITIVE_TYPE =~ BMEM.bram.*}]]
puts "VIVADO_SUMMARY: PART=$part WNS=${wns}ns WHS=${whs}ns BRAM_CELLS=$brams"

if {$write_bit} {
  write_bitstream -force [file join $out_dir minisys_rv_top.bit]
  puts "BITSTREAM_READY: [file join $orig_out minisys_rv_top.bit]"
}

if {$root ne $orig_root} {
  foreach f [glob -nocomplain -directory $out_dir *] {
    file copy -force $f [file join $orig_out [file tail $f]]
  }
}
