#!/bin/bash
# =============================================================================
# run_vcs.sh - VCS simulation of the LMS variants (Synopsys flow)
#
#   ./run_vcs.sh rtl              # RTL sim, all 4 variants (+ RTL SAIF)
#   ./run_vcs.sh gate             # gate-level sim of DC netlists (+ gate SAIF)
#   ./run_vcs.sh rtl rp_se        # one variant
#   FSDB=1 ./run_vcs.sh rtl rp_se # also dump waves -> open with:  verdi -ssf lms.fsdb
#
# Gate mode needs output/lms_<v>.v from ./run_dc.sh and the SAED32 Verilog
# cell models (path below - check it in the lab).
# Every run must print  RESULT: PASS
# =============================================================================
MODE=${1:-rtl}
ONLY=$2
SAED_V=/opt/pdks/SAED32nm/SAED32_EDK/lib/stdcell_rvt/verilog/saed32nm.v   # <-- check

cd "$(dirname "$0")"
mkdir -p logs saif cfg sim

#  name   W  WW FW MU SE
while read -r v W WW FW MU SE; do
    [ -z "$v" ] && continue
    [ -n "$ONLY" ] && [ "$ONLY" != "$v" ] && continue
    echo "================ $v ($MODE) ================"

    # parameter file (defparam) - avoids quoting problems on the command line
    cat > cfg/tb_cfg_${v}.v <<EOF
module tb_cfg;
    defparam tb_lms.W          = $W;
    defparam tb_lms.WW         = $WW;
    defparam tb_lms.FW         = $FW;
    defparam tb_lms.MU_SH      = $MU;
    defparam tb_lms.SIGN_ERROR = $SE;
    defparam tb_lms.VEC        = "../vectors/$v/";
    defparam tb_lms.SAIF_FILE  = "saif/${v}_${MODE}.saif";
endmodule
EOF

    if [ "$MODE" = "gate" ]; then
        [ -f output/lms_${v}.v ] || { echo "missing output/lms_${v}.v - run ./run_dc.sh first"; continue; }
        SRC="output/lms_${v}.v $SAED_V +define+GATE +nospecify +notimingcheck"
    else
        SRC="../rtl/lms_parallel.v"
    fi
    WAVES=""
    [ -n "$FSDB" ] && WAVES="+define+DUMP_FSDB"

    vcs -full64 +v2k -timescale=1ns/1ps -debug_access+all -kdb \
        +define+DUMP_SAIF $WAVES \
        $SRC ../tb/tb_lms.v cfg/tb_cfg_${v}.v \
        -Mdir=sim/csrc_${v}_${MODE} -o sim/simv_${v}_${MODE} \
        -l logs/vcs_${v}_${MODE}.log > /dev/null \
        || { echo "VCS compile failed - see logs/vcs_${v}_${MODE}.log"; continue; }

    ./sim/simv_${v}_${MODE} -l logs/sim_${v}_${MODE}.log | grep -E "RESULT|latency|MISMATCH"
done <<'LIST'
conv   16 24 22 6 0
rp     10 18 16 6 0
se     16 24 22 9 1
rp_se  10 18 16 9 1
LIST
