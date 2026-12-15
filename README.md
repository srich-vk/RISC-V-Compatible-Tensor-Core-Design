# RISC-V Tensor Core Design

A small **matrix-multiply accelerator** ("tensor core") written in
**Bluespec SystemVerilog (BSV)**. The repo has three microarchitectures of it,
each measured for cycles, area and logic depth, and checked against a randomised
stress testbench. The unit is designed to be attached to a pipelined RV32I CPU
as a custom RISC-V instruction later on.

Built for *Advanced Computer Architecture (CS2.501)*, IIIT Hyderabad, Monsoon 2026.

---

## Highlights

- **Three designs of the same unit**: fully combinational, K-serial, and
  K-serial with **per-row double buffering**. All three return identical
  results on every workload.
- **The submitted design (C) has the best time to solution.** It has the lowest
  cycles × logic depth on both workloads (**19–21% below** the combinational
  design) and uses **3.4× fewer cells**.
- **Analytical model matched simulation exactly.** All six cycle counts
  predicted before any RTL was written matched the Bluesim results.
- **A randomised stress test caught a real bug.** A simpler "flip the whole
  bank" double-buffering scheme passes the course testbench with 0 errors. On
  200,000 random requests it gives **9,402 wrong answers**. The per-row scheme
  used in Design C gives **0**.

## The unit

The accelerator computes `C += A × B` on 4×4×4 tiles: `Int8` inputs and `Int32`
accumulators. A host drives it through an in-order stream of 32-bit requests:

| request | effect |
|---|---|
| `LoadA` / `LoadB` | write one row of A or B |
| `Mul` | `C += A × B` |
| `ReadC` | read one row of C, and zero what was read |

Every request gets exactly one response, in order. The unit must behave as if
requests ran strictly one after another (sequential semantics), for **any**
request stream, not only the ones the testbench happens to send.

## Three microarchitectures

| | design | latency per `Mul` | multipliers | what one cycle does |
|---|---|:-:|:-:|---|
| [`MatMulA.bsv`](mini-project/MatMulA.bsv) | **A**: combinational | 1 | 64 | the whole 4×4×4 tile |
| [`MatMulB.bsv`](mini-project/MatMulB.bsv) | **B**: K-serial | 4 | 16 | one outer product; the `Mul` holds the request queue for 4 cycles |
| [`MatMulC.bsv`](mini-project/MatMulC.bsv) | **C**: K-serial + double-buffered | 4 | 16 | one outer product, while the next tile's loads land in a second bank |

**How Design C works.** A and B each keep two copies of every *row*. Two
per-row pointers track them: `cur[r]` (which copy is current) and `mul[r]`
(which copy the running `Mul` captured). A load writes in place, unless the
running `Mul` is reading that copy. In that case it writes the other bank and
moves `cur[r]` there. No data is ever copied. A row that is never reloaded
stays where it is, so streams that reuse B, or reload only part of A, are
handled correctly. `Mul` is accepted and answered in one cycle, and its four
steps run in the background.

Getting the loads and the compute to happen in the same cycle took a
scheduling fix. The `busy` flag had to be a `CReg` so that `rl_step` is
scheduled before `rl_load_*`. With a plain `Reg`, `bsc` orders them the other
way. The design is still correct but drops to 57,345 cycles on W1, slower than
Design B.

## Results

Cycles come from Bluesim. Cells and logic depth come from a Yosys synthesis flow
(yowasp-yosys 0.68). All designs have **0 errors** on both workloads:

- **W1**: a 64×64×64 product (40,960 requests)
- **W2**: a 64×512×64 product (299,008 requests)

| design | W1 cycles | W2 cycles | cells | logic depth | W1 cycles × depth | W2 cycles × depth |
|---|---:|---:|---:|---:|---:|---:|
| A: combinational | **40,961** | **299,009** | 113,160 | 71 | 2,908,231 | 21,229,639 |
| B: K-serial | 53,249 | 397,313 | **32,524** | **54** | 2,875,446 | 21,454,902 |
| C: double-buffered | 41,985 | 300,033 | 33,610 | 56 | **2,351,160** | **16,801,848** |

No single design wins on every metric. A is fastest in raw cycles, B is the
smallest and has the shortest path, and **C has the best time to solution**.
C costs only 4 stall cycles per output tile (+2.5% cycles over A on W1, +0.34%
on W2) while cutting logic depth by 21%.

The full analysis is in [`mini-project/REPORT.md`](mini-project/REPORT.md)
([PDF](mini-project/REPORT.pdf)). It covers where the cycles go, what sets the
critical path, how wide the accumulator needs to be, and when a DMA-fed version
of the unit stops being instruction-bound and becomes memory-bound.

## Verification

- **Course testbench** ([`TbMatMul.bsv`](mini-project/TbMatMul.bsv)): checks
  every response on both workloads against an independent reference.
- **Stress testbench** ([`TbStress.bsv`](mini-project/TbStress.bsv), written
  for this project): drives a random stream of 200,000 requests through all
  three designs at once. It includes back-to-back `Mul`s, `Mul`s with no loads
  in between, partial reloads, a row reloaded while a `Mul` is in flight, and
  `ReadC` right after a `Mul`. Elements cover the full `Int8` range, so
  accumulators wrap. Every response is checked against a strictly sequential
  reference.

## Running it

You need the open-source [Bluespec compiler `bsc`](https://github.com/B-Lang-org/bsc)
on your `PATH`. [`lab0/`](lab0/) walks through the install. `make depth` also
needs Yosys:

```bash
pip install --user 'yowasp-yosys==0.68.0.0.post1208'
```

Then:

```bash
cd mini-project
make            # build the submitted design, run W1 and W2, check correctness
make depth      # cell count and logic depth
make schedule   # bsc's rule-conflict report
./measure.sh    # measure all three designs (or e.g. ./measure.sh B C)
./stress.sh     # 200,000 random requests vs. a sequential reference
```

`make` ends in `mini-project: PASS`, and `./stress.sh` ends in `STRESS OK`.

## Repository layout

```
lab0/                  toolchain setup and smoke tests (course-provided)
mini-project/
  MatMulA.bsv          Design A: combinational               ┐
  MatMulB.bsv          Design B: K-serial                    │
  MatMulC.bsv          Design C: K-serial + double-buffered  │ my work
  MatMul.bsv           submitted design (= Design C)         │
  TbStress.bsv         randomised stress testbench           │
  measure.sh           runs every design through the harness │
  stress.sh            builds and runs the stress test       │
  REPORT.md / .pdf     design report and analysis            ┘
  MM_Types.bsv         interface contract                    ┐
  TbMatMul.bsv         grading testbench                     │ course-provided
  Makefile             build / measure targets               │
  area-delay.sh        Yosys area/depth flow                 │
  SPEC.pdf             project specification                 ┘
```

## Roadmap

- **Part 2:** attach the unit to **Fife**, a pipelined RV32I CPU, as a custom
  RISC-V instruction. Design C answers a `Mul` in one cycle, so in-order
  retirement won't be held up. This is one of the reasons it was chosen.

## Credits

The specification, interface (`MM_Types.bsv`), grading testbench, build scripts
and `lab0/` are by the CS2.501 course staff (Priyesh Shukla, Suresh Purini),
from [aca-monsoon26-labs](https://github.com/sureshpurini/aca-monsoon26-labs),
and remain their work. Fife comes from Rishiyur Nikhil's
[Learn Bluespec and RISC-V Design](https://github.com/rsnikhil/Learn_Bluespec_and_RISCV_Design).
