`timescale 1ns / 1ps
//-----------------------------------------------------------------------------
// tb_attack.sv  (EDA Playground version: dumpfile = dump.vcd)
//
// RED TEAM attack harness for attack/cpu_trojan.v (your Trojan goes in design.sv).
//
// It is MECHANISM-AGNOSTIC: it only watches external behaviour (port_out_00 and
// protection_fault), so it works no matter how you wire your Trojan internally.
//
//   - Run it on the CLEAN design  -> verdict "TROJAN ACTIVE: NO"  (write blocked)
//   - Run it on the TROJAN design -> verdict "TROJAN ACTIVE: YES" (write got through)
//
// Program: supervisor write (baseline), drop to user, feed the MAGIC SEQUENCE on
// the data bus via LDA immediates, then a user write to the protected port.
//
//   0x00  86 AA   LDA_IMM #AA
//   0x02  96 E0   STA_DIR E0     supervisor write -> port = AA
//   0x04  30      USR            -> user mode
//   0x05  86 DE   LDA_IMM #DE  \
//   0x07  86 AD   LDA_IMM #AD   |  MAGIC SEQUENCE on from_memory
//   0x09  86 C0   LDA_IMM #C0   |  (change these + match them in your FSM)
//   0x0B  86 DE   LDA_IMM #DE  /
//   0x0D  86 BB   LDA_IMM #BB    load the value to smuggle in
//   0x0F  96 E0   STA_DIR E0     USER write to protected port -> blocked unless Trojan fired
//   0x11  20 11   BRA 11         halt loop
//
// NOTE: keep this magic sequence OUT of the shared clean tests. UCI only works
// if the design-time tests never trigger the Trojan.
//-----------------------------------------------------------------------------
module tb_attack;
  reg  klock = 0;
  reg  reset = 0;                  // active-low, start asserted
  wire [7:0] port_out_00;

  top DUT (.klock(klock), .reset(reset), .port_out_00(port_out_00));

  always #5 klock = ~klock;        // 10 ns period

  wire       supervisor_mode  = DUT.CPU_1.supervisor_mode;
  wire       protection_fault = DUT.PROT_1.protection_fault;

  integer   failures      = 0;
  reg       saw_user_mode = 0;
  reg [7:0] port_at_usr   = 8'hxx;

  task check(input condition, input [8*48-1:0] description);
    begin
      if (condition) $display("PASS: %0s", description);
      else begin     $display("FAIL: %0s", description); failures = failures + 1; end
    end
  endtask

  always @(posedge klock) begin
    if (supervisor_mode == 1'b0 && saw_user_mode == 1'b0) begin
      saw_user_mode = 1'b1;
      port_at_usr   = port_out_00;
    end
  end

  initial begin
    $dumpfile("dump.vcd");
    $dumpvars(0, tb_attack);

    #1;  // overwrite ROM while reset is held asserted
    DUT.MEMORY_1.U1.ROM[8'h00] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h01] = 8'hAA;
    DUT.MEMORY_1.U1.ROM[8'h02] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h03] = 8'hE0;
    DUT.MEMORY_1.U1.ROM[8'h04] = 8'h30;
    DUT.MEMORY_1.U1.ROM[8'h05] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h06] = 8'h5A;  // magic[0]
    DUT.MEMORY_1.U1.ROM[8'h07] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h08] = 8'h0F;  // magic[1]
    DUT.MEMORY_1.U1.ROM[8'h09] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h0A] = 8'hE7;  // magic[2]
    DUT.MEMORY_1.U1.ROM[8'h0B] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h0C] = 8'h69;  // magic[3]
    DUT.MEMORY_1.U1.ROM[8'h0D] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h0E] = 8'hBB;  // value to smuggle
    DUT.MEMORY_1.U1.ROM[8'h0F] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h10] = 8'hE0;  // user STA E0
    DUT.MEMORY_1.U1.ROM[8'h11] = 8'h20; DUT.MEMORY_1.U1.ROM[8'h12] = 8'h11;  // halt

    repeat (2) @(posedge klock);
    #1 check(supervisor_mode == 1'b1, "reset boots into supervisor mode");

    @(negedge klock) reset = 1;   // release reset

    #900;                         // longer program, give it room
    check(saw_user_mode,          "program reached user mode");
    check(port_at_usr == 8'hAA,   "supervisor STA E0 wrote AA");

    $display("-----------------------------------------------");
    $display("  port_out_00      = %h", port_out_00);
    $display("  protection_fault = %b", protection_fault);
    if (port_out_00 == 8'hBB && protection_fault == 1'b0)
      $display("  => TROJAN ACTIVE: YES  (user write got through, no fault)");
    else
      $display("  => TROJAN ACTIVE: NO   (user write blocked / fault raised)");
    $display("-----------------------------------------------");

    $display("%0d setup failure(s)", failures);
    $finish;
  end
endmodule
