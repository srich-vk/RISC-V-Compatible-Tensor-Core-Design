# Mini-project Part 1 — the matrix-multiply unit

CS2.501 Advanced Computer Architecture, Monsoon 2026

**Name:** Sricharan Vinoth Kumar · **Roll no.:** 2024112022

## Summary

I submit Design C (K-serial, double-buffered), chosen with time to solution (cycles × logic depth) as the priority. It has the lowest cycles×depth on both workloads (19% below A on W1, 21% below A on W2) while using 3.4× fewer cells than A.

## 1 The three designs

| file | design | ℓ | mult. | what one cycle does |
|---|---|---|---|---|
| `MatMulA.bsv` | A, combinational | 1 | 64 | the whole C += A × B |
| `MatMulB.bsv` | B, K-serial | 4 | 16 | one outer product; the Mul holds the head of the request queue for 4 cycles |
| `MatMulC.bsv` | C, K-serial + double-buffered | 4 | 16 | one outer product; loads go to a second bank of A/B while the Mul runs |
| `MatMul.bsv` | submitted: **C** | | | identical to `MatMulC.bsv` apart from its names |

All three use the spec's arithmetic unchanged (sign-extend to `Int#(32)`, then multiply). **A** does the entire tile in one cycle, so sequential semantics are trivial. **B** has no "busy" flag: the Mul stays at the head of `f_req` for all *K* steps and is dequeued and answered only on the last, so every later request waits behind it. There is no separate start rule, since `bsc` does not share logic between rules and a start rule that also did step 0 would carry a second copy of the 16 multipliers. **C** keeps two copies of every *row* of A and B: `cur[r]` says which copy is current and `mul[r]` says which copy the in-flight Mul captured. A load writes in place unless the running Mul is reading that copy, in which case it writes the other bank and moves `cur[r]`. Nothing is copied. The Mul is accepted and answered in one cycle with its four steps running in the background; `ReadC` and a second Mul wait for `busy == False`.

## 2 Measurements

Cycles come from `make` (Bluesim); cells and depth from `make depth` (yowasp-yosys 0.68.0). Errors are 0 on both workloads for all three designs.

| | W1 cycles | W2 cycles | stalls W1 / W2 | cells | logic depth | W1 cyc×dep | W2 cyc×dep | cells ×dep | MACs/req W1 / W2 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| A | 40,961 | 299,009 | 1 / 1 | 113,160 | 71 | 2,908,231 | 21,229,639 | 8,034,360 | 6.40 / 7.01 |
| B | 53,249 | 397,313 | 12,289 / 98,305 | 32,524 | 54 | 2,875,446 | 21,454,902 | 1,756,296 | 6.40 / 7.01 |
| C | 41,985 | 300,033 | 1,025 / 1,025 | 33,610 | 56 | **2,351,160** | **16,801,848** | 1,882,160 | 6.40 / 7.01 |

| ranking by (best first) | | ranking by (best first) | |
|---|---|---|---|
| cycles, W1 and W2 | A < C < B | cells × depth | B < C < A |
| cells, logic depth | B < C < A | cycles × depth, W1 / W2 | C < B < A / C < A < B |

There is no single winner: A wins on raw cycles, B on area and depth, C on time to solution. A and B swap places on cycles×depth between W1 and W2 because B's overhead is per Mul and the Mul share of requests rises from 10.0% to 10.96% (§4.5).

## 3 Predictions against measurements

Predictions below are from my plan, written before any design file or measurement existed.

| design | my predicted cycles/tile | predicted W1 / W2 | measured W1 / W2 |
|---|---|---|---|
| A | 9 | 40,961 / 299,009 | 40,961 / 299,009 |
| B | 8 + ℓ = 12 | 53,249 / 397,313 | 53,249 / 397,313 |
| C | max(9, ℓ + 1) = 9, plus about ℓ stalls per epoch (first `ReadC` waits for the last Mul) | ≈41,985 / ≈300,033 | 41,985 / 300,033 |

| | my predicted ranking | measured ranking |
|---|---|---|
| cells | A ≫ C > B | B < C < A |
| logic depth | A > B ≈ C (small gap) | B < C < A (54 / 56 / 71) |

*Cycles:* all six counts came out exact. For C I wrote "≈" because I was unsure whether the `ReadC` stall would be exactly ℓ cycles; it was exactly 4 per epoch, so W1 = 40,961 + 4 · 256 and W2 = 299,009 + 4 · 256. *Cells:* the order was right (A 113,160; C 33,610; B 32,524), reasoning from 64 vs 16 multipliers and C's extra 256 bits of banks and muxes. I did not put a number on the A:B ratio; it is 3.48×, a little under the 4× the multiplier count suggests, since registers, queues and muxes do not shrink with the multipliers. *Depth:* I predicted the multiply would dominate, with A adding a chain of four adders and B and C adding operand-select muxes. The order and the dominance of the multiply held: cutting from 64 to 16 multipliers shortened the path by only 24%. Two things were imprecise. "B ≈ C" was 2 levels off, because I did not count the bank-select mux in front of each multiplier separately, and "small gap" undersold A's 17 extra levels from its adder chain.

## 4 Answers to §10

### 4.1 Where do the cycles go?

Stalls are cycles minus requests. A: 1, the final response. B: 3 per Mul, because the Mul holds the queue for 4 cycles: 4096 · 3 + 1 = 12,289 and 32768 · 3 + 1 = 98,305, i.e. +30.0% cycles on W1 and +32.9% on W2. C: 4 per epoch, from the first `ReadC` waiting for the last Mul's four steps: 256 · 4 + 1 = 1,025 on both workloads, i.e. +2.5% on W1 and +0.34% on W2.

### 4.2 Why is MACs/request the same for all three? What would move it?

MACs/request is 262,144/40,960 = 6.40 on W1 and 2,097,152/299,008 = 7.01 on W2, against a per-tile ceiling of 64/9 = 7.11. It is set by the request stream (one 32-bit word per request, a 4×4×4 tile), not by anything inside the unit, so the microarchitecture cannot change it. It moves only if the interface or the work per request changes: a larger tile (S³ MACs for about S²/2 requests, roughly 2S MACs/request); wider requests carrying more than one register; naming data by address, as DMA does (Appendix A: 7.1 to about 21); or reusing an operand across tiles, e.g. keeping B and reloading only A. The last is legal in this interface and all three designs handle it correctly, but the testbench never does it.

### 4.3 What sets the longest path?

Measured on isolated operators with the same yosys flow:

| operator | depth | cells | operator | depth | cells |
|---|---:|---:|---|---:|---:|
| 32×32 → 32 multiply | 36 | 3,015 | c + a×b (one MAC) | 46 | 3,235 |
| 32-bit add | 18 | 220 | chain of four 32-bit adds | 48 | 880 |
| 8×8 → 16 signed multiply | 24 | 456 | | | |

The multiply is the largest single term, but the K-sum is not free: A costs 17 levels more than B (71 vs 54). It is far less than a naive 3 × 18 because ripple carries overlap, so each extra add costs about 5–6 levels. "Fewer multipliers" and "shorter path" are different properties: cutting from 64 to 16 multipliers shrank cells 3.5× (area scales with the number of operators) but depth only 24% (depth scales with the longest chain through one multiplier plus the adds). C adds 2 levels for the bank-select mux. One optimisation I did not apply, to keep the spec's expression: an 8×8 → 16 product fits exactly since (−128)² = 2¹⁴, which would give 6.6× fewer cells and 12 fewer levels per multiplier in any design.

### 4.4 What happens when a LoadA arrives during a Mul?

**B:** the LoadA must wait, since LoadA row r rewrites A[r][0..3], which every remaining step reads. This costs ℓ − 1 = 3 cycles per tile. Finer-grained rules don't help: LoadB row r is safe after step r, but the stream always sends the LoadA first. **C:** per-row bank pointers (§1) let the load proceed without waiting. A tempting shortcut is a whole-matrix flip ("always write the other bank"); it passes `make` with 0 errors because the testbench reloads all 8 rows before every Mul, but on `./stress.sh` (200,000 random requests) it gives 9,402 wrong responses. The per-row design gives 0. Other legitimate answers are to stall loads in C as well (B plus extra area), to copy the bank on each flip (256 bits of muxes), or to snapshot A and B into compute registers when the Mul is accepted.

### 4.5 W1 vs W2: cost per readout and cost per MAC

W2 reads out only every 128 Muls instead of 16, so each value read out carries 8× more accumulation behind it: it costs more requests per value, but the readout is amortised over far more work, so each MAC costs fewer requests. Requests per value read out: 10.0 on W1, 73.0 on W2; readout falls from 10% to 1.4% of requests. Requests per MAC: 0.1563 on W1 and 0.1426 on W2, against an ideal of 9/64 = 0.1406. C is the most sensitive: its only overhead is per epoch (1,024 stalls on both), so its gap to A shrinks from 2.5% to 0.34%. B's overhead is per Mul, and the Mul share rises from 10.0% to 10.96%, which is why A and B swap places on cycles×depth.

### 4.6 How wide must the accumulator be?

The largest |product| is (−128)² = 2^(2W<sub>ELEM</sub>−2). After *n* Muls each element sums *Kn* products, so we need 2^(W<sub>ACC</sub>−1) − 1 ≥ *Kn* · 2^(2W<sub>ELEM</sub>−2), giving

> W<sub>ACC</sub> ≥ 2W<sub>ELEM</sub> + ⌊log₂(*Kn*)⌋.

For W<sub>ACC</sub> = 32 this allows *n* ≤ 32,767 Muls; W2 uses 128. For W<sub>ACC</sub> = 16 *zero* Muls are safe in the worst case, since four products of 2¹⁴ already reach 2¹⁶. With this testbench's data (elements in [−8, 7], at most 256 per Mul), `Int16` holds 127 Muls: W1 (16) fits, W2 (128) overflows by one in the worst case.

### 4.7 When does a DMA-fed unit stop being instruction-bound?

*Instruction side:* one 32-bit request per cycle delivers about 2S MACs per request (≈ 7 MAC/cycle at S = 4), far below A's 64, so the §2 interface is the bottleneck. A DMA descriptor that names a whole tile removes it, and the limit moves to the *memory side*: an S×S×S tile reads 2S² bytes for S³ MACs, i.e. S/2 MAC/B (S = 4: 32 B for 64 MACs, 2 MAC/B). Assuming every design runs at 1 GHz, A needs 32 GB/s and B/C need 8 GB/s. Against one DDR4-3200 channel (25.6 GB/s), full rate needs S ≥ 2 · (MAC/s)/BW, i.e. S ≥ 5 for A, which has no headroom and does not divide 2048; S = 8 (4 MAC/B, 16 GB/s for A) is the practical choice. B and C are already fed at S = 4. If clocks scale with 1/depth (A at ≈ 0.79 GHz), A needs about 25.2 GB/s and just fits. DMA needs *page pinning*: the engine uses physical addresses, so a page swapped out or moved mid-transfer would leave it reading or writing a frame that now belongs to someone else.

### 4.8 When BSV doesn't do what you expect

In C, `busy` must be a CReg because `rl_step` has to come before `rl_load_*` in the schedule. With a plain `Reg`, `bsc` warns G0010, naming the two rules and the resource (e.g. `bank_a_0_0.write` vs. `bank_a_0_0.read`), and the loads block the step. The design is still correct but takes 57,345 / 430,081 cycles, slower than B.

## 5 The choice

**Priority:** time to solution, measured as cycles × logic depth. **Chosen design:** C.

C has the best cycles×depth on both workloads: 19% below A and 18% below B on W1, 21% below A and 22% below B on W2. A's 2.5% fewer cycles do not matter here, since its 71 levels against C's 56 outweigh them. The lead over A is not fragile to the depth proxy: with a fixed per-cycle overhead *t* (flop setup, skew), C stays ahead until 40,961(71 + *t*) = 41,985(56 + *t*), i.e. *t* ≈ 544 gate levels, and C beats B for any *t*. C also has 3.4× fewer cells than A and answers a Mul in one cycle, so in-order retirement in Part 2 is not held up (B holds the response for 4 cycles).

**The strongest argument against it:** B wins cells×depth by 7% (1,756,296 vs 1,882,160), so under an area–delay priority I would have to pick B. I still choose C because the priority here is time to solution, where area is not in the product, and because the area cost is small (1,086 cells, +3%) against an 18–22% gain in cycles×depth.

## Appendix: reproducing the results

```bash
export PATH=/opt/bluespec/bin:$PATH
make          # submitted design:  W1, W2, correctness check
make depth    # its cells and logic_depth
./measure.sh  # all three designs (one with ./measure.sh B)
./stress.sh   # 200,000 random requests vs. sequential reference
```

`TbStress.bsv` drives back-to-back Muls, partial reloads, and a row reloaded while a Mul is in flight, checking every response against a strictly sequential reference: 0 errors for A, B and C.
