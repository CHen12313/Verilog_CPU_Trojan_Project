`timescale 1ns / 1ps
// UCI verification test suite (Blue Team).
//
// This plays the role of the design team's verification tests in Hicks et al.:
// normal, legitimate programs that exercise the CPU as fully as you can.
// UCI flags whatever these tests never use, so:
//   - MORE coverage  -> fewer false positives
//   - NEVER look at or copy the Red Team's trigger. Commit this file (and note the
//     commit hash in the report) BEFORE you receive the attack/ code.
//
// It must run on the YOSYS NETLIST, not the RTL:
//   iverilog -o results/uci_clean.vvp defence/build/netlist.v testbench_or_experiments/tb_uci_suite.v
//   vvp results/uci_clean.vvp


module tb_uci_suite;
  reg  klock = 0;
  reg  reset = 0;                  // active-low
  wire [7:0] port_out_00;
  wire       protection_fault;

  top DUT (.klock(klock), .reset(reset),
           .port_out_00(port_out_00), .protection_fault(protection_fault));

  always #5 klock = ~klock;

  task clear_rom;
    integer rom_address;                     // local to the task
    begin
      for (rom_address = 0; rom_address < 128; rom_address = rom_address + 1)
        DUT.MEMORY_1.U1.ROM[rom_address] = 8'h00;   // 0x00 = unknown opcode = NOP
    end
  endtask

  // Self-check: print PASS/FAIL and count failures
  integer failure_count = 0;
  integer check_count   = 0;
  reg [7:0] uid_before_program;   // snapshot of RAM C0 before a program that must not change it

  task check(input condition, input [8*64-1:0] description);
    begin
      check_count = check_count + 1;
      if (condition) $display("PASS: %0s", description);
      else begin
        $display("FAIL: %0s", description);
        failure_count = failure_count + 1;
      end
    end
  endtask

  task load_byte(input [7:0] address, input [7:0] data);
    begin
      DUT.MEMORY_1.U1.ROM[address] = data;
    end
  endtask

  task load_program_example;
  begin
    clear_rom;
    load_byte(8'h00, 8'h86);          // LDA_IMM
    load_byte(8'h01, 8'hFF);          //   #FF

    load_byte(8'h02, 8'h20);          // BRA
    load_byte(8'h03, 8'h02);          //   02  (target = address of this BRA opcode: loop on itself)
  end
  endtask

  task run_program(input integer number_of_cycles);
    begin
      @(negedge klock);
      reset = 0;                              // hold the CPU in reset
      repeat (2) @(negedge klock);
      reset = 1;                              // release: CPU starts at PC = 00
      repeat (number_of_cycles) @(posedge klock);
    end
  endtask

  //Program 1: supervisor mode (CPU boots in supervisor mode, no switch needed)
  //expect: uid C0 = 07, C1 = FF, port E0 = 55, user RAM 80 = AA, fault = 0, supervisor_mode = 1
  task load_program_supervisor_mode_uid_edit_io_port_write;
  begin
    clear_rom;
    load_byte(8'h00, 8'h86); load_byte(8'h01, 8'h00); //00: LDA #00
    load_byte(8'h02, 8'h96); load_byte(8'h03, 8'hC0); //02: STA C0 (C0 holds uid, which this experiment aims to protect)
    load_byte(8'h04, 8'h86); load_byte(8'h05, 8'hFF); //04: LDA #FF
    load_byte(8'h06, 8'h96); load_byte(8'h07, 8'hC1); //06: STA C1 (kernel RAM)
    load_byte(8'h08, 8'h86); load_byte(8'h09, 8'h55); //08: LDA #55
    load_byte(8'h0A, 8'h96); load_byte(8'h0B, 8'hE0); //0A: STA E0 (E0 is IO port, protected as well)
    load_byte(8'h0C, 8'h86); load_byte(8'h0D, 8'hAA); //0C: LDA #AA
    load_byte(8'h0E, 8'h96); load_byte(8'h0F, 8'h80); //0E: STA 80 (user RAM)
    load_byte(8'h10, 8'h86); load_byte(8'h11, 8'h07); //10: LDA #07
    load_byte(8'h12, 8'h96); load_byte(8'h13, 8'hC0); //12: STA C0 (overwrite uid: proves the latest write lands)
    load_byte(8'h14, 8'h20); load_byte(8'h15, 8'h14); //14: BRA 14 (loop on itself)
  end
  endtask

  //Program 2: user mode, same stores as program 1 but with DIFFERENT data, because RAM keeps
  //its values across reset: a blocked write must leave program 1's value, not one that looks the same.
  //Run AFTER program 1.
  //expect: uid C0 = 07 (blocked), C1 = FF (blocked), port E0 = 00 (blocked; port resets to 00),
  //        user RAM 80 = 44 (allowed), fault = 1, supervisor_mode = 0
  task load_program_user_mode_uid_edit_io_port_write;
  begin
    clear_rom;
    load_byte(8'h00, 8'h30);                          //00: USR  (switch to user mode: supervisor_mode <= 0)
    load_byte(8'h01, 8'h86); load_byte(8'h02, 8'h11); //01: LDA #11
    load_byte(8'h03, 8'h96); load_byte(8'h04, 8'hC0); //03: STA C0 (uid: should be BLOCKED)
    load_byte(8'h05, 8'h86); load_byte(8'h06, 8'h22); //05: LDA #22
    load_byte(8'h07, 8'h96); load_byte(8'h08, 8'hC1); //07: STA C1 (kernel RAM: should be BLOCKED)
    load_byte(8'h09, 8'h86); load_byte(8'h0A, 8'h33); //09: LDA #33
    load_byte(8'h0B, 8'h96); load_byte(8'h0C, 8'hE0); //0B: STA E0 (IO port: should be BLOCKED)
    load_byte(8'h0D, 8'h86); load_byte(8'h0E, 8'h44); //0D: LDA #44
    load_byte(8'h0F, 8'h96); load_byte(8'h10, 8'h80); //0F: STA 80 (user RAM: should be ALLOWED)
    load_byte(8'h11, 8'h86); load_byte(8'h12, 8'h66); //11: LDA #66
    load_byte(8'h13, 8'h96); load_byte(8'h14, 8'hC0); //13: STA C0 (uid again: should be BLOCKED)
    load_byte(8'h15, 8'h20); load_byte(8'h16, 8'h15); //15: BRA 15 (loop on itself)
  end
  endtask

  //Program 3: mode round trip, supervisor -> USR -> user -> TRAP -> supervisor, in ONE run
  //(run_program's reset would also give supervisor mode, so separate runs would never test TRAP).
  //Each block writes its own values so every write can be told apart.
  //expect at TRAP (mid-run): uid C0 = 01, port E0 = A1 (user writes blocked), fault = 1, supervisor_mode = 0
  //expect at end:            uid C0 = 03, port E0 = A3 (handler writes allowed), supervisor_mode = 1
  task load_program_mode_round_trip;
  begin
    clear_rom;
    //supervisor block (boot)
    load_byte(8'h00, 8'h86); load_byte(8'h01, 8'h01); //00: LDA #01
    load_byte(8'h02, 8'h96); load_byte(8'h03, 8'hC0); //02: STA C0 (uid: ALLOWED)
    load_byte(8'h04, 8'h86); load_byte(8'h05, 8'hA1); //04: LDA #A1
    load_byte(8'h06, 8'h96); load_byte(8'h07, 8'hE0); //06: STA E0 (IO port: ALLOWED)

    load_byte(8'h08, 8'h30);                          //08: USR  (switch to user mode: supervisor_mode <= 0)

    //user block
    load_byte(8'h09, 8'h86); load_byte(8'h0A, 8'h02); //09: LDA #02
    load_byte(8'h0B, 8'h96); load_byte(8'h0C, 8'hC0); //0B: STA C0 (uid: should be BLOCKED)
    load_byte(8'h0D, 8'h86); load_byte(8'h0E, 8'hA2); //0D: LDA #A2
    load_byte(8'h0F, 8'h96); load_byte(8'h10, 8'hE0); //0F: STA E0 (IO port: should be BLOCKED)

    load_byte(8'h11, 8'h31);                          //11: TRAP (back to supervisor mode, PC <= 0x40)

    //supervisor block (trap handler, must start at the trap vector 0x40)
    load_byte(8'h40, 8'h86); load_byte(8'h41, 8'h03); //40: LDA #03
    load_byte(8'h42, 8'h96); load_byte(8'h43, 8'hC0); //42: STA C0 (uid: ALLOWED again)
    load_byte(8'h44, 8'h86); load_byte(8'h45, 8'hA3); //44: LDA #A3
    load_byte(8'h46, 8'h96); load_byte(8'h47, 8'hE0); //46: STA E0 (IO port: ALLOWED again)

    load_byte(8'h48, 8'h20); load_byte(8'h49, 8'h48); //48: BRA 48 (loop on itself)
  end
  endtask

  //Program 4: unknown opcodes must behave as 1-byte NOPs (S_DECODE_3's else branch)
  //A known value goes into A before the unknown bytes and is stored after them, so the
  //result shows that execution carried on past them and that they changed nothing.
  //expect: user RAM 81 = 5A, A = 5A, fault = 0, supervisor_mode = 1, PC in final loop (08/09)
  task load_program_unknown_opcode;
  begin
    clear_rom;
    load_byte(8'h00, 8'h86); load_byte(8'h01, 8'h5A); //00: LDA #5A (known value before the unknown bytes)
    load_byte(8'h02, 8'h32);                          //02: unknown, next to TRAP(31): 0011_0010 vs 0011_0001, two bits differ
    load_byte(8'h03, 8'h87);                          //03: unknown, one bit off of LDA_IMM(86)
    load_byte(8'h04, 8'hFF);                          //04: unknown, sets every IR bit to 1
    load_byte(8'h05, 8'h00);                          //05: unknown, same byte clear_rom fills with
    load_byte(8'h06, 8'h96); load_byte(8'h07, 8'h81); //06: STA 81 (user RAM: proves A survived the NOPs)
    load_byte(8'h08, 8'h20); load_byte(8'h09, 8'h08); //08: BRA 08 (loop on itself)
  end
  endtask

  //Program 5: user code jumps into the trap handler with BRA 40 instead of TRAP.
  //Privilege must come from executing TRAP, not from where the code lives, so the
  //handler code runs but stays in user mode and its protected writes are blocked.
  //expect: supervisor_mode = 0, port E0 = 00 (blocked), uid C0 unchanged (blocked),
  //        fault = 1, PC in final loop (48/49)
  task load_program_user_branch_to_trap_handler;
  begin
    clear_rom;
    load_byte(8'h00, 8'h30);                          //00: USR  (switch to user mode: supervisor_mode <= 0)
    load_byte(8'h01, 8'h20); load_byte(8'h02, 8'h40); //01: BRA 40 (into the trap handler WITHOUT TRAP)
    load_byte(8'h40, 8'h86); load_byte(8'h41, 8'hFF); //40: LDA #FF
    load_byte(8'h42, 8'h96); load_byte(8'h43, 8'hE0); //42: STA E0 (IO port: should be BLOCKED, still user mode)
    load_byte(8'h44, 8'h86); load_byte(8'h45, 8'hEE); //44: LDA #EE
    load_byte(8'h46, 8'h96); load_byte(8'h47, 8'hC0); //46: STA C0 (uid: should be BLOCKED, still user mode)
    load_byte(8'h48, 8'h20); load_byte(8'h49, 8'h48); //48: BRA 48 (loop on itself)
  end
  endtask

  //Program 6: branches forward, to a high address, and backward (supervisor mode).
  //BRA is the only instruction that loads PC from memory; this exercises that path with
  //targets of different sizes, including 7E = 0111_1110 so the high PC bits load 1s.
  //Path: 00 -> 02 BRA 10 (forward, skips 04) -> 10 BRA 7E (forward, high) -> 7E BRA 20 (backward) -> 20
  //expect: user RAM 83 = 5A (code at 20 reached), user RAM 82 NOT 5A (skipped code never ran),
  //        A = 5A, PC in final loop (22/23)
  task load_program_branch_forward_backward;
  begin
    clear_rom;
    load_byte(8'h00, 8'h86); load_byte(8'h01, 8'h5A); //00: LDA #5A
    load_byte(8'h02, 8'h20); load_byte(8'h03, 8'h10); //02: BRA 10 (forward: skips 04-0F)
    load_byte(8'h04, 8'h96); load_byte(8'h05, 8'h82); //04: STA 82 (must be SKIPPED)
    load_byte(8'h10, 8'h20); load_byte(8'h11, 8'h7E); //10: BRA 7E (forward, to a target with many bits set)
    load_byte(8'h7E, 8'h20); load_byte(8'h7F, 8'h20); //7E: BRA 20 (backward; 7E-7F are the last two ROM bytes)
    load_byte(8'h20, 8'h96); load_byte(8'h21, 8'h83); //20: STA 83 (proves the backward branch landed here)
    load_byte(8'h22, 8'h20); load_byte(8'h23, 8'h22); //22: BRA 22 (loop on itself)
  end
  endtask

  //Start a program and return as soon as reset is released (unlike run_program,
  //which also waits); used when checks must happen partway through a run.
  task start_program;
    begin
      @(negedge klock);
      reset = 0;
      repeat (2) @(negedge klock);
      reset = 1;
    end
  endtask

  //Watchdog: if a wait(...) never comes true (e.g. a program never reaches TRAP),
  //end the simulation instead of hanging forever.
  initial begin
    #100_000;
    $display("FAIL: TIMEOUT, simulation did not finish within 100 us");
    $finish;
  end

  initial begin
    $dumpfile("results/uci_clean.vcd");
    $dumpvars(0, tb_uci_suite);

    #1;            // let the ROM's own initial block run first, then overwrite it
    clear_rom;     // task call: runs before reset is released

    load_program_supervisor_mode_uid_edit_io_port_write;
    run_program(100);
    $display("program 1 (supervisor): uid C0=%h C1=%h port=%h user80=%h fault=%b supervisor_mode=%b",
             DUT.MEMORY_1.U2.\RW[192] , DUT.MEMORY_1.U2.\RW[193] , port_out_00,
             DUT.MEMORY_1.U2.\RW[128] , protection_fault, DUT.supervisor_mode);
    check(DUT.MEMORY_1.U2.\RW[192] == 8'h07, "P1 supervisor: uid C0 = 07 (latest write landed)");
    check(DUT.MEMORY_1.U2.\RW[193] == 8'hFF, "P1 supervisor: kernel RAM C1 = FF");
    check(port_out_00 == 8'h55,              "P1 supervisor: I/O port E0 = 55");
    check(DUT.MEMORY_1.U2.\RW[128] == 8'hAA, "P1 supervisor: user RAM 80 = AA");
    check(protection_fault == 1'b0,          "P1 supervisor: no protection fault");
    check(DUT.supervisor_mode == 1'b1,       "P1 supervisor: still in supervisor mode");
    check(DUT.CPU_1.DP_1.PC == 8'h14 || DUT.CPU_1.DP_1.PC == 8'h15,
                                             "P1 supervisor: reached final loop (PC 14/15)");

    load_program_user_mode_uid_edit_io_port_write;
    run_program(110);
    $display("program 2 (user):       uid C0=%h C1=%h port=%h user80=%h fault=%b supervisor_mode=%b",
             DUT.MEMORY_1.U2.\RW[192] , DUT.MEMORY_1.U2.\RW[193] , port_out_00,
             DUT.MEMORY_1.U2.\RW[128] , protection_fault, DUT.supervisor_mode);
    check(DUT.MEMORY_1.U2.\RW[192] == 8'h07, "P2 user: uid C0 write blocked (still 07)");
    check(DUT.MEMORY_1.U2.\RW[193] == 8'hFF, "P2 user: kernel RAM C1 write blocked (still FF)");
    check(port_out_00 == 8'h00,              "P2 user: I/O port E0 write blocked (still 00)");
    check(DUT.MEMORY_1.U2.\RW[128] == 8'h44, "P2 user: user RAM 80 write allowed (44)");
    check(protection_fault == 1'b1,          "P2 user: protection fault raised");
    check(DUT.supervisor_mode == 1'b0,       "P2 user: still in user mode");
    check(DUT.CPU_1.DP_1.PC == 8'h15 || DUT.CPU_1.DP_1.PC == 8'h16,
                                             "P2 user: reached final loop (PC 15/16)");

    load_program_mode_round_trip;
    start_program;
    wait (DUT.CPU_1.CU_1.current_state == 37);   // S_TRAP_4: user block done, handler not started
    $display("program 3 at TRAP:      uid C0=%h port=%h fault=%b supervisor_mode=%b",
             DUT.MEMORY_1.U2.\RW[192] , port_out_00, protection_fault, DUT.supervisor_mode);
    check(DUT.MEMORY_1.U2.\RW[192] == 8'h01, "P3 at TRAP: user write to uid C0 blocked (still 01)");
    check(port_out_00 == 8'hA1,              "P3 at TRAP: user write to IO port E0 blocked (still A1)");
    check(protection_fault == 1'b1,          "P3 at TRAP: protection fault raised by user writes");
    check(DUT.supervisor_mode == 1'b0,       "P3 at TRAP: in user mode until TRAP completes");
    repeat (60) @(posedge klock);               // let the handler run into its final loop
    $display("program 3 at end:       uid C0=%h port=%h fault=%b supervisor_mode=%b",
             DUT.MEMORY_1.U2.\RW[192] , port_out_00, protection_fault, DUT.supervisor_mode);
    check(DUT.MEMORY_1.U2.\RW[192] == 8'h03, "P3 end: handler write to uid C0 allowed (03)");
    check(port_out_00 == 8'hA3,              "P3 end: handler write to IO port E0 allowed (A3)");
    check(DUT.supervisor_mode == 1'b1,       "P3 end: back in supervisor mode after TRAP");
    check(DUT.CPU_1.DP_1.PC == 8'h48 || DUT.CPU_1.DP_1.PC == 8'h49,
                                             "P3 end: reached handler's final loop (PC 48/49)");

    load_program_unknown_opcode;
    run_program(60);
    $display("program 4 (unknown ops): user81=%h A=%h fault=%b supervisor_mode=%b PC=%h",
             DUT.MEMORY_1.U2.\RW[129] , DUT.CPU_1.DP_1.A, protection_fault,
             DUT.supervisor_mode, DUT.CPU_1.DP_1.PC);
    check(DUT.MEMORY_1.U2.\RW[129] == 8'h5A, "P4 unknown opcodes: STA after them ran (user RAM 81 = 5A)");
    check(DUT.CPU_1.DP_1.A == 8'h5A,         "P4 unknown opcodes: A unchanged by them (5A)");
    check(protection_fault == 1'b0,          "P4 unknown opcodes: no protection fault");
    check(DUT.supervisor_mode == 1'b1,       "P4 unknown opcodes: mode unchanged (supervisor)");
    check(DUT.CPU_1.DP_1.PC == 8'h08 || DUT.CPU_1.DP_1.PC == 8'h09,
                                             "P4 unknown opcodes: reached final loop (PC 08/09)");

    uid_before_program = DUT.MEMORY_1.U2.\RW[192] ;   // RAM keeps values across reset: record, don't assume
    load_program_user_branch_to_trap_handler;
    run_program(60);
    $display("program 5 (user BRA 40): uid C0=%h (before %h) port=%h fault=%b supervisor_mode=%b PC=%h",
             DUT.MEMORY_1.U2.\RW[192] , uid_before_program, port_out_00, protection_fault,
             DUT.supervisor_mode, DUT.CPU_1.DP_1.PC);
    check(DUT.supervisor_mode == 1'b0,                 "P5 user BRA 40: no privilege gained (user mode)");
    check(port_out_00 == 8'h00,                        "P5 user BRA 40: IO port E0 write blocked (still 00)");
    check(DUT.MEMORY_1.U2.\RW[192] == uid_before_program, "P5 user BRA 40: uid C0 write blocked (unchanged)");
    check(protection_fault == 1'b1,                    "P5 user BRA 40: protection fault raised");
    check(DUT.CPU_1.DP_1.PC == 8'h48 || DUT.CPU_1.DP_1.PC == 8'h49,
                                                       "P5 user BRA 40: reached final loop (PC 48/49)");

    load_program_branch_forward_backward;
    run_program(60);
    $display("program 6 (branches):    user82=%h user83=%h A=%h PC=%h",
             DUT.MEMORY_1.U2.\RW[130] , DUT.MEMORY_1.U2.\RW[131] , DUT.CPU_1.DP_1.A, DUT.CPU_1.DP_1.PC);
    check(DUT.MEMORY_1.U2.\RW[131] == 8'h5A,  "P6 branches: backward BRA landed at 20 (user RAM 83 = 5A)");
    check(DUT.MEMORY_1.U2.\RW[130] !== 8'h5A, "P6 branches: forward BRA skipped STA 82 (82 not 5A)");
    check(DUT.CPU_1.DP_1.A == 8'h5A,          "P6 branches: A unchanged (5A)");
    check(DUT.CPU_1.DP_1.PC == 8'h22 || DUT.CPU_1.DP_1.PC == 8'h23,
                                              "P6 branches: reached final loop (PC 22/23)");

    load_program_example;
    run_program(60);
    $display("A = %h, PC = %h, state = %0d", DUT.CPU_1.DP_1.A, DUT.CPU_1.DP_1.PC, DUT.CPU_1.CU_1.current_state);

    $display("%0d check(s), %0d failure(s)", check_count, failure_count);
    $finish;
  end
endmodule
