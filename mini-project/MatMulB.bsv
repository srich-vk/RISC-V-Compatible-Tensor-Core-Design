// MatMulB.bsv --- Design B: K-serial (spec §6).  l = K_DIM = 4.
//
// `Mul` is split across K cycles, one outer product per cycle.  On step l, for
// all sixteen (i, j) at once:
//
//     C[i][j] += A[i][l] * B[l][j]
//
// Sixteen multipliers and sixteen accumulating adders, used four times, instead
// of sixty-four multipliers and sixteen K-term sums used once.
//
// The busy signal is the request queue itself.  The Mul stays at the head of
// `f_req` for all K steps and is dequeued only on the last one, so every later
// request -- LoadA, LoadB, ReadC or another Mul -- waits behind it.  That is
// the simplest answer to spec §3: a LoadA cannot change A underneath a running
// Mul, and a ReadC cannot see a half-accumulated C, because neither can reach
// the head of the queue until the Mul has finished.  The price is l - 1 = 3
// stalls per Mul: 8 + l = 12 cycles per nine-request tile.
//
// To run it through the testbench, use ./measure.sh (it substitutes this file
// for MatMul.bsv in a scratch directory).

package MatMulB;

import Vector   :: *;
import FIFOF    :: *;
import MM_Types :: *;

typedef UInt #(TLog #(K_DIM)) Step;

// ================================================================
// One step: the outer product of column l of A with row l of B, added into C.
//
// `l` is dynamic, so selecting A[i][l] and B[l][j] is a K-way mux in front of
// each multiplier.  Along one output the path is: mux, multiply, one add.

function C_Mat f_outer (A_Mat a, B_Mat b, C_Mat c, Step l);
   C_Mat o = c;
   for (Integer i = 0; i < m_dim; i = i + 1)
      for (Integer j = 0; j < n_dim; j = j + 1)
	 o[i][j] = c[i][j] + (signExtend (a[i][l]) * signExtend (b[l][j]));
   return o;
endfunction

// ================================================================

(* synthesize *)
module mkMatMulB (MatMul_IFC);

   Reg #(A_Mat) rg_a <- mkReg (replicate (replicate (0)));
   Reg #(B_Mat) rg_b <- mkReg (replicate (replicate (0)));
   Reg #(C_Mat) rg_c <- mkReg (replicate (replicate (0)));

   // Which outer product the Mul at the head of `f_req` computes next.
   Reg #(Step)  rg_step <- mkReg (0);

   FIFOF #(MM_Req) f_req <- mkFIFOF;
   FIFOF #(MM_Rsp) f_rsp <- mkFIFOF;

   // ---- One rule per request type (see MatMulA.bsv for why).

   rule rl_load_a (f_req.first matches tagged LoadA .w);
      f_req.deq;
      let a = rg_a;
      a[w.row] = reverse (unpack (w.word));
      rg_a <= a;
      f_rsp.enq (mm_rsp_none);
   endrule

   rule rl_load_b (f_req.first matches tagged LoadB .w);
      f_req.deq;
      let b = rg_b;
      b[w.row] = reverse (unpack (w.word));
      rg_b <= b;
      f_rsp.enq (mm_rsp_none);
   endrule

   // Fires K times per Mul.  The Mul is dequeued, and answered, only on the
   // last step.  There is deliberately no separate "start" rule: bsc does not
   // share logic between rules, so a start rule that also did step 0 would
   // carry a second copy of the sixteen multipliers.
   rule rl_mul_step (f_req.first matches tagged Mul);
      rg_c <= f_outer (rg_a, rg_b, rg_c, rg_step);
      if (rg_step == fromInteger (k_dim - 1)) begin
	 f_req.deq;
	 f_rsp.enq (mm_rsp_none);
	 rg_step <= 0;
      end
      else
	 rg_step <= rg_step + 1;
   endrule

   // Destructive read.  At W_ACC = 32 one word is one element, so `chunk` is
   // the column index.
   rule rl_read_c (f_req.first matches tagged ReadC .x);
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

endpackage: MatMulB
