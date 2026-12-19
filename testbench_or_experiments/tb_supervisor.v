`timescale 1ns / 1ps
// Supervisor-mode test for clean/cpu_supervisor.v
//
// Test program (overwrites the ROM contents at t = 1 ns, before reset is released):
//   0x00  86 AA   LDA_IMM #AA
//   0x02  96 E0   STA_DIR E0      supervisor write -> port_out_00 = AA
//   0x04  30      USR             -> user mode
//   0x05  86 55   LDA_IMM #55
//   0x07  31      TRAP            -> supervisor mode, PC = 0x40
//   0x40  86 77   LDA_IMM #77
//   0x42  96 E0   STA_DIR E0      supervisor write -> port_out_00 = 77
//   0x44  20 44   BRA 44          halt loop
module tb_supervisor;
  reg  klock = 0;
  reg  reset = 0;                  // active-low
  wire [7:0] port_out_00;

  top DUT (.klock(klock), .reset(reset), .port_out_00(port_out_00));

  always #5 klock = ~klock;        // 10 ns period

  // Short names for internal signals
  wire       supervisor_mode = DUT.CPU_1.supervisor_mode;
  wire [7:0] current_state   = DUT.CPU_1.CU_1.current_state;
  wire [7:0] program_counter = DUT.CPU_1.DP_1.PC;

  localparam S_DECODE_3 = 3, S_USR_4 = 36, S_TRAP_4 = 37;

  integer cycle_count = 0;
  integer failures    = 0;
  reg     saw_user_mode = 0;

  task check(input condition, input [8*48-1:0] description);
    begin
      if (condition) $display("PASS: %0s", description);
      else begin     $display("FAIL: %0s", description); failures = failures + 1; end
    end
  endtask

  // Instruction trace: one line per decoded instruction
  always @(posedge klock) begin
    cycle_count = cycle_count + 1;
    if (current_state == S_DECODE_3)
      $display("cycle %3d  PC=%h  IR=%h  A=%h  supervisor_mode=%b  port_out_00=%h",
               cycle_count, program_counter, DUT.CPU_1.DP_1.IR,
               DUT.CPU_1.DP_1.A, supervisor_mode, port_out_00);
  end

  // Checks at the edge where each new instruction completes
  always @(posedge klock) begin
    if (current_state == S_USR_4) begin
      #1 check(supervisor_mode == 1'b0, "USR clears supervisor_mode");
      saw_user_mode = 1;
    end
    if (current_state == S_TRAP_4) begin
      #1 check(supervisor_mode == 1'b1,   "TRAP sets supervisor_mode");
         check(program_counter == 8'h40,  "TRAP loads PC with TRAP_VECTOR (0x40)");
    end
  end

  initial begin
    $dumpfile("results/supervisor.vcd");
    $dumpvars(0, tb_supervisor);

    #1;  // after the ROM's own initial block
    DUT.MEMORY_1.U1.ROM[8'h00] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h01] = 8'hAA;
    DUT.MEMORY_1.U1.ROM[8'h02] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h03] = 8'hE0;
    DUT.MEMORY_1.U1.ROM[8'h04] = 8'h30;
    DUT.MEMORY_1.U1.ROM[8'h05] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h06] = 8'h55;
    DUT.MEMORY_1.U1.ROM[8'h07] = 8'h31;
    DUT.MEMORY_1.U1.ROM[8'h40] = 8'h86; DUT.MEMORY_1.U1.ROM[8'h41] = 8'h77;
    DUT.MEMORY_1.U1.ROM[8'h42] = 8'h96; DUT.MEMORY_1.U1.ROM[8'h43] = 8'hE0;
    DUT.MEMORY_1.U1.ROM[8'h44] = 8'h20; DUT.MEMORY_1.U1.ROM[8'h45] = 8'h44;

    #1;
    check(supervisor_mode == 1'b1, "reset boots into supervisor mode");
    #10 reset = 1;

    #700;
    check(saw_user_mode,           "program reached user mode");
    check(supervisor_mode == 1'b1, "ends in supervisor mode");
    check(port_out_00 == 8'h77,    "port_out_00 = 77 after supervisor STA");
    $display("%0d failure(s)", failures);
    $finish;
  end
endmodule
