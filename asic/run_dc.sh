#!/bin/bash
# run_dc.sh - Design Compiler synthesis of all 4 variants (or one: ./run_dc.sh rp_se)
cd "$(dirname "$0")"
mkdir -p logs
for v in ${1:-conv rp se rp_se}; do
    echo "================ DC: $v ================"
    VARIANT=$v dc_shell -f dc_lms.tcl > logs/dc_${v}.out 2>&1
    grep -E "Total cell area" reports/${v}_area.rpt | head -1
    grep -m1 "slack" reports/${v}_dc_setup.rpt
done
./summarize.sh
