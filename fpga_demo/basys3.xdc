## Basys 3 (xc7a35tcpg236-1)  -  LMS audio denoiser demo
## No audio jack on Basys 3: PWM is on Pmod JA pin 1 (J1). Put an RC low-pass
## (1 kOhm series, 47 nF to GND) on it and feed a small amplified speaker.
## Build with top_demo generics RST_LOW=0 OPEN_DRAIN=0 (build_demo.tcl does this).

set_property -dict {PACKAGE_PIN W5  IOSTANDARD LVCMOS33} [get_ports clk]
create_clock -name sys_clk -period 10.000 [get_ports clk]

## btnC
set_property -dict {PACKAGE_PIN U18 IOSTANDARD LVCMOS33} [get_ports rst_btn]

## btnU: send the recording to the PC again
set_property -dict {PACKAGE_PIN T18 IOSTANDARD LVCMOS33} [get_ports btn_cap]
## USB-UART: FPGA transmit -> PC (RsTx)
set_property -dict {PACKAGE_PIN A18 IOSTANDARD LVCMOS33} [get_ports uart_tx]

set_property -dict {PACKAGE_PIN V17 IOSTANDARD LVCMOS33} [get_ports {sw[0]}]
set_property -dict {PACKAGE_PIN V16 IOSTANDARD LVCMOS33} [get_ports {sw[1]}]

set_property -dict {PACKAGE_PIN U16 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN E19 IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN U19 IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN V19 IOSTANDARD LVCMOS33} [get_ports {led[3]}]
set_property -dict {PACKAGE_PIN W18 IOSTANDARD LVCMOS33} [get_ports {led[4]}]
set_property -dict {PACKAGE_PIN U15 IOSTANDARD LVCMOS33} [get_ports {led[5]}]
set_property -dict {PACKAGE_PIN U14 IOSTANDARD LVCMOS33} [get_ports {led[6]}]
set_property -dict {PACKAGE_PIN V14 IOSTANDARD LVCMOS33} [get_ports {led[7]}]

## JA1
set_property -dict {PACKAGE_PIN J1  IOSTANDARD LVCMOS33} [get_ports aud_pwm]
## JA2 (unused, held high)
set_property -dict {PACKAGE_PIN L2  IOSTANDARD LVCMOS33} [get_ports aud_sd]

set_false_path -from [get_ports {rst_btn sw[*] btn_cap}]
set_false_path -to   [get_ports {led[*] aud_pwm aud_sd uart_tx}]
