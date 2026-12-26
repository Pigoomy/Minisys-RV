# =============================================================================
# program_fpga.tcl — 使用 Vivado Hardware Manager 通过 JTAG 下载比特流到 Minisys 开发板
# 用法：vivado -mode batch -nojournal -nolog -source scripts/program_fpga.tcl [-tclargs <bit_file>]
# =============================================================================
set script_dir [file dirname [file normalize [info script]]]
set root_dir   [file dirname $script_dir]
set bit_file   [file join $root_dir "build" "vivado" "minisys_rv_top.bit"]

if {$argc >= 1} {
    set bit_file [file normalize [lindex $argv 0]]
}

if {![file exists $bit_file]} {
    puts "ERROR: Bitstream file not found: $bit_file"
    exit 1
}

open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets]
if {[llength $targets] == 0} {
    puts "ERROR: No JTAG hardware target detected."
    disconnect_hw_server
    close_hw_manager
    exit 1
}

set target [lindex $targets 0]
puts "INFO: Opening JTAG target: $target"
open_hw_target $target

set target_dev ""
foreach dev [get_hw_devices] {
    if {[string match "*xc7a100t*" [get_property PART $dev]] || [string match "*xc7a100t*" [get_property NAME $dev]]} {
        set target_dev $dev
        break
    }
}

if {$target_dev eq ""} {
    puts "ERROR: xc7a100t FPGA device not found on JTAG chain: [get_hw_devices]"
    close_hw_target
    disconnect_hw_server
    close_hw_manager
    exit 1
}

puts "INFO: Programming $target_dev ([get_property PART $target_dev]) with $bit_file ..."
set_property PROGRAM.FILE $bit_file $target_dev
set_property PROBES.FILE {} $target_dev
set_property FULL_PROBES.FILE {} $target_dev
program_hw_devices $target_dev
refresh_hw_device $target_dev

puts "INFO: JTAG programming succeeded!"
close_hw_target
disconnect_hw_server
close_hw_manager
exit 0
