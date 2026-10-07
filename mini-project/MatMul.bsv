// MatMul.bsv --- the submitted design: Design C, K-serial with double buffering.
//
// Identical to MatMulC.bsv except for the package and module names.  See that
// file, and REPORT.md, for the other two designs and the comparison.
//
// The arithmetic is Design B's: one outer product per cycle, K cycles per Mul,
// sixteen multipliers.  What changes is that A and B each have two banks, so
// the next tile's loads can proceed while a Mul is still reading the current
// tile.  A Mul is accepted, and answered, in one cycle; its K steps then run in
// the background while the request stream carries on.
//
// ---- When does a bank "flip"?
//
// Not per tile.  Flipping a whole matrix at each Mul is only correct if every
// tile reloads every row before its Mul -- which the testbench happens to do,
// but spec §3 does not promise.  A stream that keeps B and reloads only A (or
// reloads one row) would then multiply against a stale bank.
//
// Instead every ROW has its own pointer:
//
//   cur_a[r]  which bank holds the architecturally current row r of A
//   mul_a[r]  which bank the Mul in flight is reading row r from
//
// A Mul captures `cur` into `mul` when it starts.  A load of row r writes the
// current copy in place, unless the running Mul is reading that copy, in
// which case it writes the other bank and moves `cur` over to it.  So a row in
// use is never overwritten, a row not reloaded is still found where it was,
// and nothing is ever copied.
//
// ---- Hazards that remain (spec §3)
//
//   * ReadC while a Mul is in flight: every element of C is updated on every
//     step, so a ReadC waits until the Mul has finished.
//   * Mul while a Mul is in flight: the arithmetic is busy; it waits.
//
// Both waits stall the queue, and that is the cost of this design: about l
// cycles once per epoch, when the first ReadC lands behind the last Mul.
//
// ---- Scheduling
//
// For loads to overlap the Mul, `rl_step` and `rl_load_*` must fire in the same
// cycle.  `rl_step` reads the banks and a load writes them, so the order has
// to be rl_step < rl_load_*.  A load also has to see `busy`, which `rl_step`
// writes, so `busy` is a CReg: rl_step uses port 0 and loads read port 1.
// With a plain register those two orderings contradict each other: bsc warns
// (G0010), makes the loads more urgent, and rl_step then only runs in cycles
// with no load.  Still correct, but slower than Design B: 57,345 cycles on W1.
// `make schedule` shows the conflict.

package MatMul;

import Vector   :: *;
import FIFOF    :: *;
import MM_Types :: *;

typedef UInt #(TLog #(K_DIM)) Step;

typedef Vector #(K_DIM, Elem) A_Row;
typedef Vector #(N_DIM, Elem) B_Row;

// ================================================================
// One step: the outer product of column l of A with row l of B, added into C.
// Identical to Design B's.

function C_Mat f_outer (A_Mat a, B_Mat b, C_Mat c, Step l);
   C_Mat o = c;
   for (Integer i = 0; i < m_dim; i = i + 1)
      for (Integer j = 0; j < n_dim; j = j + 1)
	 o[i][j] = c[i][j] + (signExtend (a[i][l]) * signExtend (b[l][j]));
   return o;
endfunction

// ================================================================

(* synthesize *)
module mkMatMul (MatMul_IFC);

   // bank[k][r] is row r of bank k.
   Vector #(2, Vector #(M_DIM, Reg #(A_Row))) bank_a <-
      replicateM (replicateM (mkReg (replicate (0))));
   Vector #(2, Vector #(K_DIM, Reg #(B_Row))) bank_b <-
      replicateM (replicateM (mkReg (replicate (0))));

   Reg #(Vector #(M_DIM, Bit #(1))) rg_cur_a <- mkReg (replicate (0));
   Reg #(Vector #(K_DIM, Bit #(1))) rg_cur_b <- mkReg (replicate (0));
   Reg #(Vector #(M_DIM, Bit #(1))) rg_mul_a <- mkReg (replicate (0));
   Reg #(Vector #(K_DIM, Bit #(1))) rg_mul_b <- mkReg (replicate (0));

   Reg #(C_Mat) rg_c <- mkReg (replicate (replicate (0)));

   // A Mul is in flight; rg_step is its next outer product.
   Reg #(Bool)  crg_busy [2] <- mkCReg (2, False);
   Reg #(Step)  rg_step      <- mkReg (0);

   FIFOF #(MM_Req) f_req <- mkFIFOF;
   FIFOF #(MM_Rsp) f_rsp <- mkFIFOF;

   // ---- Loads.  Write row r's current copy in place, unless the Mul in
   // flight is reading it; then write the other bank and point `cur` there.

   function Bit #(1) f_target (Bit #(1) cur, Bit #(1) mul) =
      (crg_busy[1] && (mul == cur)) ? ~cur : cur;

   rule rl_load_a (f_req.first matches tagged LoadA .w);
      f_req.deq;
      let cur = rg_cur_a;
      let t   = f_target (cur[w.row], rg_mul_a[w.row]);
      bank_a[t][w.row] <= reverse (unpack (w.word));
      cur[w.row] = t;
      rg_cur_a <= cur;
      f_rsp.enq (mm_rsp_none);
   endrule

   rule rl_load_b (f_req.first matches tagged LoadB .w);
      f_req.deq;
      let cur = rg_cur_b;
      let t   = f_target (cur[w.row], rg_mul_b[w.row]);
      bank_b[t][w.row] <= reverse (unpack (w.word));
      cur[w.row] = t;
      rg_cur_b <= cur;
      f_rsp.enq (mm_rsp_none);
   endrule

   // ---- Mul.  Accept it, answer it, and freeze the row pointers it will
   // read.  The arithmetic happens in rl_step over the next K cycles.

   rule rl_mul (f_req.first matches tagged Mul &&& !crg_busy[0]);
      f_req.deq;
      rg_mul_a    <= rg_cur_a;
      rg_mul_b    <= rg_cur_b;
      crg_busy[0] <= True;
      f_rsp.enq (mm_rsp_none);
   endrule

   rule rl_step (crg_busy[0]);
      A_Mat a = newVector;
      B_Mat b = newVector;
      for (Integer i = 0; i < m_dim; i = i + 1)
	 a[i] = bank_a[rg_mul_a[i]][i];
      for (Integer l = 0; l < k_dim; l = l + 1)
	 b[l] = bank_b[rg_mul_b[l]][l];

      rg_c <= f_outer (a, b, rg_c, rg_step);
      if (rg_step == fromInteger (k_dim - 1)) begin
	 crg_busy[0] <= False;
	 rg_step     <= 0;
      end
      else
	 rg_step <= rg_step + 1;
   endrule

   // ---- Destructive read; waits for any Mul in flight to finish.  At
   // W_ACC = 32 one word is one element, so `chunk` is the column index.

   rule rl_read_c (f_req.first matches tagged ReadC .x &&& !crg_busy[0]);
      f_req.deq;
      let c = rg_c;
      Acc v = c [x.row][x.chunk];
      c [x.row][x.chunk] = 0;
      rg_c <= c;
      f_rsp.enq (mm_rsp_value (pack (v)));
   endrule

   method Action req (MM_Req r) = f_req.enq (r);

   method ActionValue #(MM_Rsp) rsp;
      f_rsp.deq;
      return f_rsp.first;
   endmethod
endmodule

endpackage: MatMul
