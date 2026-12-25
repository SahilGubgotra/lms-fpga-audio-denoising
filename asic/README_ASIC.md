# Synopsys ASIC flow (VCS → Design Compiler → PrimeTime), SAED32nm

This is an extra chapter for the project. The same four LMS variants are synthesized as an ASIC and compared on area, timing and power. The RTL and testbench are the same files as in the FPGA flow.

Run everything from this `asic/` folder on the lab Linux machine. First load the Synopsys tools (`source` your lab's setup script), then copy the whole `lms_fpga` folder there.

```
cd lms_fpga/asic
chmod +x *.sh

./run_vcs.sh rtl      # 1. RTL simulation: all 4 must print RESULT: PASS
./run_dc.sh           # 2. Design Compiler: area + netlists      (~5-15 min)
./run_vcs.sh gate     # 3. gate-level sim of the netlists: PASS again + SAIF activity
./run_pt.sh           # 4. PrimeTime: timing + power using the SAIF
cat asic_results.csv  # final table: area, cells, slack, Fmax, power
```

## What each step proves

| Step | Result for the report |
|---|---|
| `run_vcs.sh rtl` | the RTL works in VCS (independent of Icarus/Vivado) |
| `run_dc.sh` | **area (µm²)** and cell count per variant: `reports/<v>_area.rpt` |
| `run_vcs.sh gate` | the **synthesized netlist** still gives bit-exact output |
| `run_pt.sh` | **sign-off timing** (`reports/<v>_pt_setup.rpt`) and **power** (`reports/<v>_pt_power.rpt`) |

## Waves in Verdi

```
FSDB=1 ./run_vcs.sh rtl rp_se
verdi -ssf lms.fsdb &
```

In Verdi, add `tb_lms/dut/x_in`, `d_in`, `e_out` and the weights `w`. Right-click → Analog to see the waveforms.

## Things to check in the lab

1. **Library path.** These scripts use the path from the lab's `full_adder` script:
   `/opt/pdks/SAED32nm/SAED32_EDK/lib/stdcell_rvt/db_nldm/saed32rvt_ss0p95v125c.db`
2. **Cell Verilog models** for gate-level sim (`SAED_V` at the top of `run_vcs.sh`).
   Find the real file with:
   `ls /opt/pdks/SAED32nm/SAED32_EDK/lib/stdcell_rvt/verilog/`
3. **PrimeTime PX license.** Power needs it. If `report_power` errors, use the DC power report instead (`reports/<v>_dc_power.rpt`).
4. **Power units.** Check the units in the power report (W or mW).

The power is measured with the testbench feeding samples back to back at 100 MHz, i.e. at maximum throughput. That is the fair condition for comparing the variants.
