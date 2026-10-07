#!/usr/bin/env bash
# stress.sh --- build and run TbStress.bsv: a random request stream checked
# against the sequential reference, for designs A, B and C at once.
set -euo pipefail
cd "$(dirname "$0")"

D=.stress
mkdir -p "$D"
FLAGS="-sim -aggressive-conditions -no-warn-action-shadowing -bdir $D -simdir $D -info-dir $D"

{ bsc $FLAGS -u -g mkTbStress TbStress.bsv &&
  bsc $FLAGS -e mkTbStress -o "$D/mkTbStress.bexe"; } > "$D/build.log" 2>&1 \
    || { tail -20 "$D/build.log"; exit 1; }

"$D/mkTbStress.bexe" | tee "$D/run.log"
grep -q '^STRESS OK' "$D/run.log"
