#!/usr/bin/env bash
# measure.sh --- run every design through the unmodified harness and tabulate.
#
#   ./measure.sh            all of MatMulA.bsv, MatMulB.bsv, MatMulC.bsv
#   ./measure.sh B C        just those
#
# The testbench imports package `MatMul` and instantiates `mkMatMul`, so each
# design is renamed into a scratch directory .design-X/ next to a copy of the
# harness, and measured there with the stock `make` and `make depth`.  The
# scratch directory has to live here: yowasp-yosys can only see files at or
# below its working directory.
#
# Prints the measurement table of spec §8: five measured columns and three
# derived ones.  Exits non-zero if any design returns a wrong answer.
set -euo pipefail
cd "$(dirname "$0")"

# area-delay.sh finds the bsc Verilog primitives at $(dirname bsc)/../lib.  If
# `bsc` on PATH is a symlink (e.g. /usr/sbin/bsc -> /opt/bluespec/bin/bsc) that
# lands in the wrong tree, so put the real install first.
command -v bsc >/dev/null || { echo "error: bsc not on PATH" >&2; exit 1; }
export PATH="$(dirname "$(readlink -f "$(command -v bsc)")"):$PATH"

designs=("$@")
[ ${#designs[@]} -gt 0 ] || designs=(A B C)

MACS_W1=262144
MACS_W2=2097152

rows=()
fail=0
for X in "${designs[@]}"; do
    src="MatMul$X.bsv"
    [ -f "$src" ] || { echo "error: no $src" >&2; exit 1; }
    d=".design-$X"
    rm -rf "$d"; mkdir -p "$d"
    cp TbMatMul.bsv MM_Types.bsv Makefile area-delay.sh "$d/"
    sed -e "s/\bMatMul$X\b/MatMul/g" -e "s/\bmkMatMul$X\b/mkMatMul/g" \
        "$src" > "$d/MatMul.bsv"

    echo "== design $X: simulate" >&2
    ( cd "$d" && make check > sim.log 2>&1 ) || { echo "   FAILED, see $d/sim.log" >&2; fail=1; }
    echo "== design $X: cells and logic depth" >&2
    ( cd "$d" && make depth > depth.log 2>&1 ) || { echo "   FAILED, see $d/depth.log" >&2; fail=1; continue; }

    # "  W1             40960    40961        1        0"
    read -r w1_req w1_cyc w1_stl w1_err < <(awk '$1=="W1"{print $2,$3,$4,$5}' "$d/sim.log")
    read -r w2_req w2_cyc w2_stl w2_err < <(awk '$1=="W2"{print $2,$3,$4,$5}' "$d/sim.log")
    cells=$(sed -n 's/.*cells= *\([0-9]*\).*/\1/p' "$d/depth.log")
    depth=$(sed -n 's/.*logic_depth= *\([0-9]*\).*/\1/p' "$d/depth.log")
    [ "$w1_err" = 0 ] && [ "$w2_err" = 0 ] || fail=1

    rows+=("$X $w1_req $w1_cyc $w1_stl $w1_err $w2_req $w2_cyc $w2_stl $w2_err $cells $depth")
done

echo
echo "| design | W1 cycles | W2 cycles | stalls W1 / W2 | errors | cells | logic_depth | W1 cycles×depth | W2 cycles×depth | cells×depth | MACs/req W1 / W2 |"
echo "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|"
for r in "${rows[@]}"; do
    echo "$r" | awk -v m1=$MACS_W1 -v m2=$MACS_W2 '{
        printf "| %s | %d | %d | %d / %d | %d | %d | %d | %d | %d | %d | %.2f / %.2f |\n",
               $1, $3, $7, $4, $8, $5 + $9, $10, $11,
               $3 * $11, $7 * $11, $10 * $11, m1 / $2, m2 / $6 }'
done
echo

if [ $fail -ne 0 ]; then
    echo "measure: FAIL -- a design was wrong or did not build" >&2
    exit 1
fi
echo "measure: all designs correct on W1 and W2"
