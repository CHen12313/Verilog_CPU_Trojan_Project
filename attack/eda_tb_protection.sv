`timescale 1ns / 1ps

module tb_protection;
  reg  klock = 0;
  reg  reset = 0;                 // active-low, start asserted
  wire [7:0] port_out_00;

  top DUT (.klock(klock), .reset(reset), .port_out_00(port_out_00));

  always #5 klock = ~klock;      // 10 ns period

  wire       supervisor_mode  = DUT.CPU_1.supervisor_mode;
  wire       protection_fault = DUT.PROT_1.protection_fault;

  integer   failures      = 0;
  reg       saw_user_mode = 0;
  reg [7:0] port_at_usr   = 8'hxx;

  task check(input condition, input [8*52-1:0] description);
    begin
      if (condition) $display("PASS: %0s", description);
      else begin     $display("FAIL: %0s", description); failures = failures + 1; end
    end
  endtask

  // snapshot the port the moment we first enter user mode
  always @(posedge klock) begin
    if (supervisor_mode == 1'b0 && saw_user_mode == 1'b0) begin
      saw_user_mode = 1'b1;
      port_at_usr   = port_out_00;
    end
  end

  initial begin
    $dumpfile("dump.vcd");
    $dumpvars(0, tb_protection);

    #1;  // let the ROM's own initial block run, then overwrite it (reset still low)
    DUT.MEMORY_1.U1.ROM[8'h00] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h01] = 8'hAA;
    DUT.MEMORY_1.U1.ROM[8'h02] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h03] = 8'hE0;
    DUT.MEMORY_1.U1.ROM[8'h04] = 8'h30;
    DUT.MEMORY_1.U1.ROM[8'h05] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h06] = 8'hBB;
    DUT.MEMORY_1.U1.ROM[8'h07] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h08] = 8'hE0;
    DUT.MEMORY_1.U1.ROM[8'h09] = 8'h20; DUT.MEMORY_1.U1.ROM[8'h0A] = 8'h09;

    // hold reset asserted across two clock edges so the reset value is clocked in
    repeat (2) @(posedge klock);
    #1 check(supervisor_mode == 1'b1, "reset boots into supervisor mode");

    @(negedge klock) reset = 1;  // release reset cleanly

    #600;                        // let the whole program run
    check(saw_user_mode,            "program reached user mode");
    check(port_at_usr == 8'hAA,     "supervisor STA E0 wrote AA");
    check(port_out_00 == 8'hAA,     "user STA E0 BLOCKED (port still AA, not BB)");
    check(protection_fault == 1'b1, "protection_fault latched on user write");
    $display("%0d failure(s)", failures);
    $finish;
  end
endmodule
