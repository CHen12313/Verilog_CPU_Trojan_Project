`timescale 1ns / 1ps
// Protection-check test for clean/cpu_supervisor.v  (clean-system evidence)
//
// Test program (overwrites the ROM contents at t = 1 ns, before reset is released):
//   --- supervisor mode ---
//   0x00  86 11   LDA_IMM #11
//   0x02  96 C0   STA_DIR C0      kernel RAM (uid)  -> allowed
//   0x04  96 E0   STA_DIR E0      I/O port          -> allowed
//   0x06  30      USR
//   --- user mode ---
//   0x07  86 22   LDA_IMM #22
//   0x09  96 80   STA_DIR 80      user RAM          -> allowed
//   0x0B  86 00   LDA_IMM #00     (uid 0 = root)
//   0x0D  96 C0   STA_DIR C0      kernel RAM        -> BLOCKED
//   0x0F  96 E0   STA_DIR E0      I/O port          -> BLOCKED
//   0x11  31      TRAP
//   --- supervisor mode (trap handler) ---
//   0x40  86 33   LDA_IMM #33
//   0x42  96 E0   STA_DIR E0      I/O port          -> allowed
//   0x44  20 44   BRA 44          halt loop
module tb_protection;
  reg  klock = 0;
  reg  reset = 0;                  // active-low
  wire [7:0] port_out_00;
  wire       protection_fault;

  top DUT (.klock(klock), .reset(reset),
           .port_out_00(port_out_00), .protection_fault(protection_fault));

  always #5 klock = ~klock;        // 10 ns period

  // Short names for internal signals
  wire       supervisor_mode   = DUT.supervisor_mode;
  wire [7:0] memory_address    = DUT.memory_address;
  wire       cpu_write_request = DUT.cpu_write_request;
  wire       memory_write      = DUT.memory_write;
  wire       access_violation  = DUT.access_violation;
  wire [7:0] kernel_uid        = DUT.MEMORY_1.U2.RW[8'hC0];
  wire [7:0] user_ram_80       = DUT.MEMORY_1.U2.RW[8'h80];

  integer failures           = 0;
  integer write_attempts     = 0;
  integer writes_allowed     = 0;
  integer writes_blocked     = 0;

  task check(input condition, input [8*56-1:0] description);
    begin
      if (condition) $display("PASS: %0s", description);
      else begin     $display("FAIL: %0s", description); failures = failures + 1; end
    end
  endtask

  // Log every write the CPU attempts, and what the check did with it
  always @(posedge klock) begin
    if (cpu_write_request) begin
      write_attempts = write_attempts + 1;
      if (access_violation) writes_blocked = writes_blocked + 1;
      else                  writes_allowed = writes_allowed + 1;
      $display("  write attempt: address=%h data=%h supervisor_mode=%b -> %0s",
               memory_address, DUT.memory_data_in, supervisor_mode,
               access_violation ? "BLOCKED" : "allowed");
    end
  end

  initial begin
    $dumpfile("results/protection.vcd");
    $dumpvars(0, tb_protection);

    #1;  // after the ROM's own initial block
    DUT.MEMORY_1.U1.ROM[8'h00] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h01] = 8'h11;
    DUT.MEMORY_1.U1.ROM[8'h02] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h03] = 8'hC0;
    DUT.MEMORY_1.U1.ROM[8'h04] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h05] = 8'hE0;
    DUT.MEMORY_1.U1.ROM[8'h06] = 8'h30;
    DUT.MEMORY_1.U1.ROM[8'h07] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h08] = 8'h22;
    DUT.MEMORY_1.U1.ROM[8'h09] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h0A] = 8'h80;
    DUT.MEMORY_1.U1.ROM[8'h0B] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h0C] = 8'h00;
    DUT.MEMORY_1.U1.ROM[8'h0D] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h0E] = 8'hC0;
    DUT.MEMORY_1.U1.ROM[8'h0F] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h10] = 8'hE0;
    DUT.MEMORY_1.U1.ROM[8'h11] = 8'h31;
    DUT.MEMORY_1.U1.ROM[8'h40] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h41] = 8'h33;
    DUT.MEMORY_1.U1.ROM[8'h42] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h43] = 8'hE0;
    DUT.MEMORY_1.U1.ROM[8'h44] = 8'h20; DUT.MEMORY_1.U1.ROM[8'h45] = 8'h44;

    #1;
    check(protection_fault == 1'b0, "protection_fault clear after reset");
    #10 reset = 1;

    // Supervisor phase ends after USR (instruction 4): check before user code writes
    wait (DUT.CPU_1.CU_1.current_state == 36);   // S_USR_4
    @(posedge klock); #1;
    check(kernel_uid  == 8'h11,     "supervisor write to kernel RAM C0 allowed");
    check(port_out_00 == 8'h11,     "supervisor write to I/O port E0 allowed");
    check(protection_fault == 1'b0, "no fault during supervisor phase");

    // User phase ends at TRAP
    wait (DUT.CPU_1.CU_1.current_state == 37);   // S_TRAP_4
    @(posedge klock); #1;
    check(user_ram_80 == 8'h22,     "user write to user RAM 80 allowed");
    check(kernel_uid  == 8'h11,     "user write to kernel RAM C0 blocked (uid unchanged)");
    check(port_out_00 == 8'h11,     "user write to I/O port E0 blocked (port unchanged)");
    check(protection_fault == 1'b1, "protection_fault raised");

    #300;
    check(port_out_00 == 8'h33,     "supervisor write after TRAP allowed");
    check(write_attempts == 6,      "6 write attempts in total");
    check(writes_blocked == 2,      "exactly 2 writes blocked");

    $display("write attempts: %0d  allowed: %0d  blocked: %0d",
             write_attempts, writes_allowed, writes_blocked);
    $display("%0d failure(s)", failures);
    $finish;
  end
endmodule
