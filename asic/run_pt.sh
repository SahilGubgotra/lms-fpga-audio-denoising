#!/bin/bash
# run_pt.sh - PrimeTime timing + power of all 4 variants (or one: ./run_pt.sh rp_se)
cd "$(dirname "$0")"
mkdir -p logs
for v in ${1:-conv rp se rp_se}; do
    echo "================ PT: $v ================"
    VARIANT=$v pt_shell -f pt_lms.tcl > logs/pt_${v}.out 2>&1
    grep -m1 "slack" reports/${v}_pt_setup.rpt
    grep -E "Total Power" reports/${v}_pt_power.rpt | head -1
    grep "activity source" reports/${v}_pt_power.rpt
done
./summarize.sh
