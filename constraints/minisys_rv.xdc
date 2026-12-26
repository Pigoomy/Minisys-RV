# ==============================================================================
# Minisys-RV SoC Master Constraint File (Minisys Board: xc7a100tfgg484-1)
# Derived from official Minisys schematics (Supplementary Handout v1.5 Ch.1/Ch.3)
# ==============================================================================

set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]

# ------------------------------------------------------------------------------
# 1. 100 MHz System Oscillator & S6 Master Reset Button
# ------------------------------------------------------------------------------
set_property -dict {PACKAGE_PIN Y18 IOSTANDARD LVCMOS33} [get_ports fpga_clk]
create_clock -name sys_clk_100m -period 10.000 -waveform {0.000 5.000} [get_ports fpga_clk]

set_property -dict {PACKAGE_PIN P20 IOSTANDARD LVCMOS33} [get_ports fpga_rst]
set_false_path -from [get_ports fpga_rst]

# ------------------------------------------------------------------------------
# 2. Cross Push Buttons S1..S5 (+1.5V Bank 35)
# ------------------------------------------------------------------------------
set_property -dict {PACKAGE_PIN R1 IOSTANDARD LVCMOS15} [get_ports {btn_in[0]}]
set_property -dict {PACKAGE_PIN P1 IOSTANDARD LVCMOS15} [get_ports {btn_in[1]}]
set_property -dict {PACKAGE_PIN P5 IOSTANDARD LVCMOS15} [get_ports {btn_in[2]}]
set_property -dict {PACKAGE_PIN P4 IOSTANDARD LVCMOS15} [get_ports {btn_in[3]}]
set_property -dict {PACKAGE_PIN P2 IOSTANDARD LVCMOS15} [get_ports {btn_in[4]}]

# ------------------------------------------------------------------------------
# 3. 24 Slide Switches SW0..SW23 (Table 3-1 & Ex_11 led_lights.xdc)
# ------------------------------------------------------------------------------
set_property -dict {PACKAGE_PIN W4  IOSTANDARD LVCMOS33} [get_ports {sw_in[0]}]
set_property -dict {PACKAGE_PIN R4  IOSTANDARD LVCMOS33} [get_ports {sw_in[1]}]
set_property -dict {PACKAGE_PIN T4  IOSTANDARD LVCMOS33} [get_ports {sw_in[2]}]
set_property -dict {PACKAGE_PIN T5  IOSTANDARD LVCMOS33} [get_ports {sw_in[3]}]
set_property -dict {PACKAGE_PIN U5  IOSTANDARD LVCMOS33} [get_ports {sw_in[4]}]
set_property -dict {PACKAGE_PIN W6  IOSTANDARD LVCMOS33} [get_ports {sw_in[5]}]
set_property -dict {PACKAGE_PIN W5  IOSTANDARD LVCMOS33} [get_ports {sw_in[6]}]
set_property -dict {PACKAGE_PIN U6  IOSTANDARD LVCMOS33} [get_ports {sw_in[7]}]
set_property -dict {PACKAGE_PIN V5  IOSTANDARD LVCMOS33} [get_ports {sw_in[8]}]
set_property -dict {PACKAGE_PIN R6  IOSTANDARD LVCMOS33} [get_ports {sw_in[9]}]
set_property -dict {PACKAGE_PIN T6  IOSTANDARD LVCMOS33} [get_ports {sw_in[10]}]
set_property -dict {PACKAGE_PIN Y6  IOSTANDARD LVCMOS33} [get_ports {sw_in[11]}]
set_property -dict {PACKAGE_PIN AA6 IOSTANDARD LVCMOS33} [get_ports {sw_in[12]}]
set_property -dict {PACKAGE_PIN V7  IOSTANDARD LVCMOS33} [get_ports {sw_in[13]}]
set_property -dict {PACKAGE_PIN AB7 IOSTANDARD LVCMOS33} [get_ports {sw_in[14]}]
set_property -dict {PACKAGE_PIN AB6 IOSTANDARD LVCMOS33} [get_ports {sw_in[15]}]
set_property -dict {PACKAGE_PIN V9  IOSTANDARD LVCMOS33} [get_ports {sw_in[16]}]
set_property -dict {PACKAGE_PIN V8  IOSTANDARD LVCMOS33} [get_ports {sw_in[17]}]
set_property -dict {PACKAGE_PIN AA8 IOSTANDARD LVCMOS33} [get_ports {sw_in[18]}]
set_property -dict {PACKAGE_PIN AB8 IOSTANDARD LVCMOS33} [get_ports {sw_in[19]}]
set_property -dict {PACKAGE_PIN Y8  IOSTANDARD LVCMOS33} [get_ports {sw_in[20]}]
set_property -dict {PACKAGE_PIN Y7  IOSTANDARD LVCMOS33} [get_ports {sw_in[21]}]
set_property -dict {PACKAGE_PIN W9  IOSTANDARD LVCMOS33} [get_ports {sw_in[22]}]
set_property -dict {PACKAGE_PIN Y9  IOSTANDARD LVCMOS33} [get_ports {sw_in[23]}]

# ------------------------------------------------------------------------------
# 4. 24 LEDs: Green GLD0..7 [7:0], Yellow YLD0..7 [15:8], Red RLD0..7 [23:16]
# ------------------------------------------------------------------------------
set_property -dict {PACKAGE_PIN A21 IOSTANDARD LVCMOS33} [get_ports {led_out[0]}]
set_property -dict {PACKAGE_PIN E22 IOSTANDARD LVCMOS33} [get_ports {led_out[1]}]
set_property -dict {PACKAGE_PIN D22 IOSTANDARD LVCMOS33} [get_ports {led_out[2]}]
set_property -dict {PACKAGE_PIN E21 IOSTANDARD LVCMOS33} [get_ports {led_out[3]}]
set_property -dict {PACKAGE_PIN D21 IOSTANDARD LVCMOS33} [get_ports {led_out[4]}]
set_property -dict {PACKAGE_PIN G21 IOSTANDARD LVCMOS33} [get_ports {led_out[5]}]
set_property -dict {PACKAGE_PIN G22 IOSTANDARD LVCMOS33} [get_ports {led_out[6]}]
set_property -dict {PACKAGE_PIN F21 IOSTANDARD LVCMOS33} [get_ports {led_out[7]}]

set_property -dict {PACKAGE_PIN J17 IOSTANDARD LVCMOS33} [get_ports {led_out[8]}]
set_property -dict {PACKAGE_PIN L14 IOSTANDARD LVCMOS33} [get_ports {led_out[9]}]
set_property -dict {PACKAGE_PIN L15 IOSTANDARD LVCMOS33} [get_ports {led_out[10]}]
set_property -dict {PACKAGE_PIN L16 IOSTANDARD LVCMOS33} [get_ports {led_out[11]}]
set_property -dict {PACKAGE_PIN K16 IOSTANDARD LVCMOS33} [get_ports {led_out[12]}]
set_property -dict {PACKAGE_PIN M15 IOSTANDARD LVCMOS33} [get_ports {led_out[13]}]
set_property -dict {PACKAGE_PIN M16 IOSTANDARD LVCMOS33} [get_ports {led_out[14]}]
set_property -dict {PACKAGE_PIN M17 IOSTANDARD LVCMOS33} [get_ports {led_out[15]}]

set_property -dict {PACKAGE_PIN N19 IOSTANDARD LVCMOS33} [get_ports {led_out[16]}]
set_property -dict {PACKAGE_PIN N20 IOSTANDARD LVCMOS33} [get_ports {led_out[17]}]
set_property -dict {PACKAGE_PIN M20 IOSTANDARD LVCMOS33} [get_ports {led_out[18]}]
set_property -dict {PACKAGE_PIN K13 IOSTANDARD LVCMOS33} [get_ports {led_out[19]}]
set_property -dict {PACKAGE_PIN K14 IOSTANDARD LVCMOS33} [get_ports {led_out[20]}]
set_property -dict {PACKAGE_PIN M13 IOSTANDARD LVCMOS33} [get_ports {led_out[21]}]
set_property -dict {PACKAGE_PIN L13 IOSTANDARD LVCMOS33} [get_ports {led_out[22]}]
set_property -dict {PACKAGE_PIN K17 IOSTANDARD LVCMOS33} [get_ports {led_out[23]}]

# ------------------------------------------------------------------------------
# 5. 8-Digit Common-Anode 7-Segment Display (Active-Low)
# ------------------------------------------------------------------------------
set_property -dict {PACKAGE_PIN C19 IOSTANDARD LVCMOS33} [get_ports {seg_an_n[0]}]
set_property -dict {PACKAGE_PIN E19 IOSTANDARD LVCMOS33} [get_ports {seg_an_n[1]}]
set_property -dict {PACKAGE_PIN D19 IOSTANDARD LVCMOS33} [get_ports {seg_an_n[2]}]
set_property -dict {PACKAGE_PIN F18 IOSTANDARD LVCMOS33} [get_ports {seg_an_n[3]}]
set_property -dict {PACKAGE_PIN E18 IOSTANDARD LVCMOS33} [get_ports {seg_an_n[4]}]
set_property -dict {PACKAGE_PIN B20 IOSTANDARD LVCMOS33} [get_ports {seg_an_n[5]}]
set_property -dict {PACKAGE_PIN A20 IOSTANDARD LVCMOS33} [get_ports {seg_an_n[6]}]
set_property -dict {PACKAGE_PIN A18 IOSTANDARD LVCMOS33} [get_ports {seg_an_n[7]}]

set_property -dict {PACKAGE_PIN F15 IOSTANDARD LVCMOS33} [get_ports {seg_ca_n[0]}]
set_property -dict {PACKAGE_PIN F13 IOSTANDARD LVCMOS33} [get_ports {seg_ca_n[1]}]
set_property -dict {PACKAGE_PIN F14 IOSTANDARD LVCMOS33} [get_ports {seg_ca_n[2]}]
set_property -dict {PACKAGE_PIN F16 IOSTANDARD LVCMOS33} [get_ports {seg_ca_n[3]}]
set_property -dict {PACKAGE_PIN E17 IOSTANDARD LVCMOS33} [get_ports {seg_ca_n[4]}]
set_property -dict {PACKAGE_PIN C14 IOSTANDARD LVCMOS33} [get_ports {seg_ca_n[5]}]
set_property -dict {PACKAGE_PIN C15 IOSTANDARD LVCMOS33} [get_ports {seg_ca_n[6]}]
set_property -dict {PACKAGE_PIN E13 IOSTANDARD LVCMOS33} [get_ports {seg_ca_n[7]}]

# ------------------------------------------------------------------------------
# 6. 4x4 Matrix Keypad (+1.5V Bank 35: Rows K5..K8, Cols K1..K4)
# ------------------------------------------------------------------------------
set_property -dict {PACKAGE_PIN M2 IOSTANDARD LVCMOS15} [get_ports {keypad_row_n[0]}]
set_property -dict {PACKAGE_PIN K6 IOSTANDARD LVCMOS15} [get_ports {keypad_row_n[1]}]
set_property -dict {PACKAGE_PIN J6 IOSTANDARD LVCMOS15} [get_ports {keypad_row_n[2]}]
set_property -dict {PACKAGE_PIN L5 IOSTANDARD LVCMOS15} [get_ports {keypad_row_n[3]}]

set_property -dict {PACKAGE_PIN K4 IOSTANDARD LVCMOS15} [get_ports {keypad_col_n[0]}]
set_property -dict {PACKAGE_PIN J4 IOSTANDARD LVCMOS15} [get_ports {keypad_col_n[1]}]
set_property -dict {PACKAGE_PIN L3 IOSTANDARD LVCMOS15} [get_ports {keypad_col_n[2]}]
set_property -dict {PACKAGE_PIN K3 IOSTANDARD LVCMOS15} [get_ports {keypad_col_n[3]}]

# ------------------------------------------------------------------------------
# 7. Buzzer (PWM) & Type-C USB-UART
# ------------------------------------------------------------------------------
set_property -dict {PACKAGE_PIN A19 IOSTANDARD LVCMOS33} [get_ports buzzer_out]
set_property -dict {PACKAGE_PIN Y19 IOSTANDARD LVCMOS33} [get_ports uart_rx]
set_property -dict {PACKAGE_PIN V18 IOSTANDARD LVCMOS33} [get_ports uart_tx]

# Asynchronous board I/O false paths (all inputs synchronized inside RTL)
set_false_path -from [get_ports {btn_in[*] sw_in[*] keypad_col_n[*] uart_rx}]
set_false_path -to   [get_ports {led_out[*] seg_an_n[*] seg_ca_n[*] keypad_row_n[*] buzzer_out uart_tx}]
