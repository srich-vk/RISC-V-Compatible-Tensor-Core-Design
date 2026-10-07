// TbStress.bsv --- a random request stream, checked against the sequential
// reference, for all three designs.  NOT part of the grading harness.
//
// TbMatMul always loads all four rows of A and of B before every Mul, so it
// cannot tell a design that is correct from one that merely works for that
// pattern.  Spec §3 is about ANY request stream.  This one is random: Muls with
// no loads in between, back-to-back Muls, partial reloads, the same row loaded
// twice while a Mul is in flight, ReadC straight after a Mul.  Elements cover
// the full Int#(8) range, so C wraps; the reference wraps the same way.
//
// Every response is checked, not only ReadC's: a Load or Mul must answer
// has_value = False, so the stream stays in lockstep.
//
//   ./stress.sh

package TbStress;

import Vector   :: *;
import FIFOF    :: *;
import LFSR     :: *;
import MM_Types :: *;
import MatMulA  :: *;
import MatMulB  :: *;
import MatMulC  :: *;

Integer n_reqs = 200000;

function C_Mat ref_mac (A_Mat a, B_Mat b, C_Mat c);
   C_Mat o = c;
   for (Integer i = 0; i < m_dim; i = i + 1)
      for (Integer j = 0; j < n_dim; j = j + 1) begin
	 Acc s = c[i][j];
	 for (Integer l = 0; l < k_dim; l = l + 1)
	    s = s + (signExtend (a[i][l]) * signExtend (b[l][j]));
	 o[i][j] = s;
      end
   return o;
endfunction

interface Stress_IFC;
   method Bool       done;
   method Bit #(32)  cycles;
   method Bit #(32)  errs;
   method Bit #(32)  reads;
endinterface

module mkStress #(module #(MatMul_IFC) mkDut, Bit #(32) seed) (Stress_IFC);

   MatMul_IFC dut <- mkDut;

   LFSR #(Bit #(32)) lfsr_ctl <- mkLFSR_32;
   LFSR #(Bit #(32)) lfsr_dat <- mkLFSR_32;
   Reg #(Bool)       rg_init  <- mkReg (False);

   Reg #(A_Mat)      rg_a     <- mkReg (replicate (replicate (0)));
   Reg #(B_Mat)      rg_b     <- mkReg (replicate (replicate (0)));
   Reg #(C_Mat)      rg_c     <- mkReg (replicate (replicate (0)));

   Reg #(Bit #(32))  rg_issued <- mkReg (0);
   Reg #(Bit #(32))  rg_seen   <- mkReg (0);
   Reg #(Bit #(32))  rg_reads  <- mkReg (0);
   Reg #(Bit #(32))  rg_errs   <- mkReg (0);
   Reg #(Bit #(32))  rg_cycle  <- mkReg (0);
   Reg #(Bit #(32))  rg_end    <- mkReg (0);

   // Expected response for every request, in order.
   FIFOF #(MM_Rsp) f_expect <- mkSizedFIFOF (1024);

   rule rl_cycle;
      rg_cycle <= rg_cycle + 1;
   endrule

   rule rl_init (! rg_init);
      lfsr_ctl.seed (seed);
      lfsr_dat.seed (~seed);
      rg_init <= True;
   endrule

   rule rl_drive (rg_init && rg_issued < fromInteger (n_reqs));
      Bit #(32) r = lfsr_ctl.value;
      Bit #(32) w = lfsr_dat.value;
      Bit #(8) row = zeroExtend (r[4:3]);
      Bit #(8) col = zeroExtend (r[6:5]);

      // 1/4 LoadA, 1/4 LoadB, 3/8 Mul, 1/8 ReadC.
      case (r[2:0])
	 0, 1: begin
		  dut.req (tagged LoadA MM_Wr {row: row, chunk: 0, word: w});
		  let a = rg_a;  a[row] = reverse (unpack (w));  rg_a <= a;
		  f_expect.enq (mm_rsp_none);
	       end
	 2, 3: begin
		  dut.req (tagged LoadB MM_Wr {row: row, chunk: 0, word: w});
		  let b = rg_b;  b[row] = reverse (unpack (w));  rg_b <= b;
		  f_expect.enq (mm_rsp_none);
	       end
	 4, 5, 7: begin
		  dut.req (tagged Mul);
		  rg_c <= ref_mac (rg_a, rg_b, rg_c);
		  f_expect.enq (mm_rsp_none);
	       end
	 6:    begin
		  dut.req (tagged ReadC MM_Rd {row: row, chunk: col});
		  let c = rg_c;
		  f_expect.enq (mm_rsp_value (pack (c[row][col])));
		  c[row][col] = 0;
		  rg_c <= c;
	       end
      endcase

      lfsr_ctl.next;
      lfsr_dat.next;
      rg_issued <= rg_issued + 1;
   endrule

   rule rl_check;
      let got <- dut.rsp;
      let want = f_expect.first;  f_expect.deq;
      if (got.has_value != want.has_value || got.value != want.value) begin
	 if (rg_errs < 5)
	    $display ("      mismatch at response %0d: got ", rg_seen, fshow (got),
		      ", expected ", fshow (want));
	 rg_errs <= rg_errs + 1;
      end
      if (want.has_value) rg_reads <= rg_reads + 1;
      if (rg_seen == fromInteger (n_reqs - 1)) rg_end <= rg_cycle;
      rg_seen <= rg_seen + 1;
   endrule

   method Bool      done   = (rg_seen == fromInteger (n_reqs));
   method Bit #(32) cycles = rg_end;
   method Bit #(32) errs   = rg_errs;
   method Bit #(32) reads  = rg_reads;
endmodule

(* synthesize *)
module mkTbStress (Empty);

   Stress_IFC a <- mkStress (mkMatMulA, 32'h1234_5678);
   Stress_IFC b <- mkStress (mkMatMulB, 32'h1234_5678);
   Stress_IFC c <- mkStress (mkMatMulC, 32'h1234_5678);

   Reg #(Bool) rg_done <- mkReg (False);

   function Action row (String name, Stress_IFC s);
      action
	 $display ("  %s %9d %8d %8d %8d", name,
		   n_reqs, s.reads, s.cycles, s.errs);
      endaction
   endfunction

   rule rl_report (! rg_done && a.done && b.done && c.done);
      rg_done <= True;
      $display ("Random stream, %0d requests, same stream for every design", n_reqs);
      $display ("");
      $display ("  design      requests    reads   cycles   errors");
      $display ("  ----------  --------  -------  -------  -------");
      row ("A         ", a);
      row ("B         ", b);
      row ("C         ", c);
      $display ("");
      if ((a.errs | b.errs | c.errs) == 0)
	 $display ("STRESS OK  (all designs match the sequential reference)");
      else
	 $display ("STRESS FAILED");
      $finish (0);
   endrule
endmodule

endpackage: TbStress
