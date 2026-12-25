#!/bin/bash
# summarize.sh - collect DC area + PrimeTime slack/power into asic_results.csv
cd "$(dirname "$0")"
OUT=asic_results.csv
echo "variant,area_um2,cells,dc_slack_ns,pt_slack_ns,Fmax_MHz,pt_total_power_W" > $OUT
for v in conv rp se rp_se; do
    area=$(awk '/Total cell area/ {print $NF; exit}' reports/${v}_area.rpt 2>/dev/null)
    cells=$(awk '/Number of cells:/ {print $NF; exit}' reports/${v}_area.rpt 2>/dev/null)
    dcs=$(awk '/slack \(/ {print $NF; exit}' reports/${v}_dc_setup.rpt 2>/dev/null)
    pts=$(awk '/slack \(/ {print $NF; exit}' reports/${v}_pt_setup.rpt 2>/dev/null)
    s=${pts:-$dcs}
    fmax=""
    [ -n "$s" ] && fmax=$(awk -v s="$s" 'BEGIN {printf "%.1f", 1000/(10-s)}')
    pwr=$(awk '/Total Power/ {for (i=1;i<=NF;i++) if ($i ~ /^[0-9.]+e?[-+]?[0-9]*$/) {print $i; exit}}' \
          reports/${v}_pt_power.rpt 2>/dev/null)
    echo "$v,$area,$cells,$dcs,$pts,$fmax,$pwr" >> $OUT
done
column -s, -t $OUT
