CS4093 CA - King et al. (LEET 2008) attack vs Hicks et al. (S&P 2010) BlueChip/UCI defence
Reproduction level: Level 2 (same core mechanism, simplified model)

Folder layout
  clean/                     clean baseline CPU
  attack/                    CPU with malicious circuit (Red Team)
  defence/                   UCI analysis + BlueChip-rewritten CPU (Blue Team)
  testbench_or_experiments/  testbenches and test programs
  results/                   VCDs, logs, tables, plots

Provenance
  clean/top.v
    Source : GitHub gist "Verilog CPU code for Spartan 7 FPGA" by ScienceElectronicsFun
             https://gist.github.com/ScienceElectronicsFun/8d6abad3d293b6dc9773049a1ed1747f
             (single revision, created 2021-11-07)
    Origin : Brock J. LaMeres, "Introduction to Logic Circuits & Logic Design with Verilog", 2nd ed.
    SHA-256: fcce8cc807325351aeb8bbaf9cba1c39745ab41dca640e9c2616ae3b0bda9eec
    Licence: none stated on the gist
    Status : unmodified upstream copy, kept as the provenance reference

  clean/cpu_supervisor.v
    Copy of clean/top.v with team changes, each marked "[CA]":
      control_unit: supervisor_mode register (reset = 1); opcodes USR (0x30) and
                    TRAP (0x31); states S_USR_4, S_TRAP_4; PRIVILEGE_MODE_REGISTER block
      data_path   : Bus2_Sel = 2'b11 selects constant TRAP_VECTOR (0x40)
      cpu         : supervisor_mode exposed as an output
      top         : write path now goes cpu -> protection_check -> memory;
                    new output protection_fault
      protection_check (new module): user-mode writes to 0xC0-0xFF are suppressed,
                    access_violation pulses, protection_fault latches until reset.
                    0xC0-0xDF = kernel RAM (uid byte at 0xC0), 0xE0-0xFF = I/O.
                    Write protection only (ISA has no load-from-address).

  testbench_or_experiments/tb_clean.v
    Written by the team. Checks the ROM program (LDA #AA ; STA E0 ; BRA 00)
    drives port_out_00 = 0xAA. Also used as a regression test on cpu_supervisor.v.

  testbench_or_experiments/tb_supervisor.v
    Written by the team. Loads a test program into ROM and checks reset -> supervisor,
    USR -> user, TRAP -> supervisor with PC = 0x40.

  testbench_or_experiments/tb_protection.v
    Written by the team. Clean-system security evidence: 6 write attempts across
    supervisor/user mode; checks 4 allowed (supervisor C0/E0, user 80, supervisor E0
    after TRAP) and 2 blocked (user C0, user E0) with protection_fault raised.

Tools
  Icarus Verilog 12, Yosys, Python 3

Run (clean baseline)
  iverilog -o results/clean.vvp clean/top.v testbench_or_experiments/tb_clean.v
  vvp results/clean.vvp

Run (protection check, clean-system evidence)
  iverilog -o results/protection.vvp clean/cpu_supervisor.v testbench_or_experiments/tb_protection.v
  vvp results/protection.vvp

Run (supervisor mode)
  iverilog -o results/supervisor.vvp clean/cpu_supervisor.v testbench_or_experiments/tb_supervisor.v
  vvp results/supervisor.vvp
