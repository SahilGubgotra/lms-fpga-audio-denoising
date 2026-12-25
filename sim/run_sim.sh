#!/usr/bin/env bash
# run_sim.sh - simulate every variant with Icarus Verilog and check against the
# Python golden vectors. Run python/run_experiments.py first.
#
#   cd sim && ./run_sim.sh            # all variants
#   cd sim && ./run_sim.sh rp_se      # one variant
set -e
cd "$(dirname "$0")"

# name   W  WW FW MU_SH SIGN_ERROR   (must match python/config.py)
VARIANTS="
conv    16 24 22 6 0
rp      10 18 16 6 0
se      16 24 22 9 1
rp_se   10 18 16 9 1
"

echo "$VARIANTS" | while read -r name W WW FW MU SE; do
    [ -z "$name" ] && continue
    [ -n "$1" ] && [ "$1" != "$name" ] && continue
    echo "=== $name ==="
    iverilog -g2005 -o "tb_$name.vvp" \
        -Ptb_lms.W=$W -Ptb_lms.WW=$WW -Ptb_lms.FW=$FW \
        -Ptb_lms.MU_SH=$MU -Ptb_lms.SIGN_ERROR=$SE \
        -Ptb_lms.VEC=\"../vectors/$name/\" \
        ../rtl/lms_parallel.v ../tb/tb_lms.v
    vvp -n "tb_$name.vvp" | grep -E "RESULT|latency|MISMATCH|N="
done
