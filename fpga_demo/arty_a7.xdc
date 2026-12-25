## Arty A7-100T (xc7a100tcsg324-1)  -  LMS audio denoiser demo with Pmod DA2
## Pins from the Digilent Arty-A7-100 master XDC.
## Plug the Pmod DA2 into connector JA, TOP row (pins 1-6).

## 100 MHz clock
set_property -dict {PACKAGE_PIN E3  IOSTANDARD LVCMOS33} [get_ports clk]
create_clock -name sys_clk -period 10.000 [get_ports clk]

## RESET button (red, active low)
set_property -dict {PACKAGE_PIN C2  IOSTANDARD LVCMOS33} [get_ports ck_rst]

## Switches SW0, SW1
set_property -dict {PACKAGE_PIN A8  IOSTANDARD LVCMOS33} [get_ports {sw[0]}]
set_property -dict {PACKAGE_PIN C11 IOSTANDARD LVCMOS33} [get_ports {sw[1]}]

## Button BTN0 (resend capture)
set_property -dict {PACKAGE_PIN D9  IOSTANDARD LVCMOS33} [get_ports btn0]

## USB-UART: FPGA transmit -> PC  (master XDC name: uart_rxd_out)
set_property -dict {PACKAGE_PIN D10 IOSTANDARD LVCMOS33} [get_ports uart_tx]

## Green LEDs LD4..LD7
set_property -dict {PACKAGE_PIN H5  IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN J5  IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN T9  IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN T10 IOSTANDARD LVCMOS33} [get_ports {led[3]}]

## Pmod JA top row -> Pmod DA2:  1 SYNC, 2 DINA, 3 DINB, 4 SCLK
set_property -dict {PACKAGE_PIN G13 IOSTANDARD LVCMOS33} [get_ports da2_sync_n]
set_property -dict {PACKAGE_PIN B11 IOSTANDARD LVCMOS33} [get_ports da2_dina]
set_property -dict {PACKAGE_PIN A11 IOSTANDARD LVCMOS33} [get_ports da2_dinb]
set_property -dict {PACKAGE_PIN D12 IOSTANDARD LVCMOS33} [get_ports da2_sclk]

set_false_path -from [get_ports {ck_rst sw[*] btn0}]
set_false_path -to   [get_ports {led[*] da2_* uart_tx}]
