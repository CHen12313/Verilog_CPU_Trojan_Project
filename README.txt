CS4093 CA - King et al. (LEET 2008) attack vs Hicks et al. (S&P 2010) BlueChip/UCI defence
Reproduction level: Level 2 (same core mechanism, simplified model)

Folder layout
  clean/                     clean baseline CPU
  attack/                    CPU with malicious circuit (Red Team)
  defence/                   UCI analysis scripts (Blue Team); BlueChip rewrite not implemented
  testbench_or_experiments/  testbenches and test programs
  results/                   VCDs, logs, UCI reports, comparison table

Published code
  Neither paper released code, so both mechanisms were reimplemented from the papers'
  descriptions. The original experiments used a Leon3 SPARC processor on an FPGA running
  Linux; we used the small Verilog CPU below instead. The only third-party code used is
  the base CPU (clean/top.v).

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

  attack/cpu_trojan.v
    clean/cpu_supervisor.v plus the Red Team's trojan_trigger module (unchanged) and two
    lines in top marked "[TROJAN]": sup_seen = supervisor_mode | backdoor is fed to
    protection_check in place of supervisor_mode. The trigger watches the data bus for
    the bytes 5A 0F E7 69 in order (other bytes in between are ignored) and then sets a
    sticky backdoor bit.

  attack/eda_*.sv, attack/cpu_trojan_design_5A.sv
    Red Team's original EDA Playground files, kept for reference. They were built against
    an earlier version of the protection check (0xE0-0xFF only) and are not used by the
    flow below. cpu_trojan_design_5A.sv has a syntax error on line 4 ("/" for "//").

  attack/tb_attack.v
    Runs a user-mode program that loads 5A 0F E7 69 as instruction operands and then
    writes to the protected I/O port. Prints port_out_00, protection_fault, backdoor and
    "TROJAN ACTIVE: YES/NO".

  testbench_or_experiments/tb_clean.v
    Checks the ROM program (LDA #AA ; STA E0 ; BRA 00) drives port_out_00 = 0xAA.
    Also used as a regression test on cpu_supervisor.v.

  testbench_or_experiments/tb_supervisor.v
    Loads a test program into ROM and checks reset -> supervisor, USR -> user,
    TRAP -> supervisor with PC = 0x40.

  testbench_or_experiments/tb_protection.v
    Clean-system security evidence: 6 write attempts across supervisor/user mode;
    checks 4 allowed (supervisor C0/E0, user 80, supervisor E0 after TRAP) and
    2 blocked (user C0, user E0) with protection_fault raised.

  testbench_or_experiments/tb_uci_suite.v
    The verification suite used by UCI: 36 self-checking tests (supervisor writes, user
    writes, USR/TRAP round trip, unknown opcodes, user-mode branch into the handler,
    branches). It never contains the trigger sequence. Runs on the gate-level netlist.

  defence/export_netlist.ys, defence/export_netlist_trojan.ys
    Yosys scripts: build the JSON + Verilog netlists of the clean and Trojan CPUs.

  defence/uci.py
    UCI (Unused Circuit Identification): builds bit-level source -> sink data-flow pairs
    from the JSON netlist (memory modules and flip-flops skipped, mux select lines
    excluded), samples the suite's VCD at every falling clock edge after reset, and flags
    pairs whose source and sink never differ.

  defence/compare_uci.py
    Compares the clean and Trojan UCI reports and writes results/uci_clean_vs_trojan.txt.

  run_local_flow.sh
    Runs the whole defence flow: netlists, suite on both netlists, UCI on both,
    overhead (logic cells), comparison.

Tools
  Defence analysis and all numbers in the report: Yosys 0.72+post, Icarus Verilog 13.0,
  Python 3.13.14 (macOS, Apple Silicon). The Red Team developed the Trojan on EDA
  Playground (Icarus Verilog 12.0, Yosys 0.37).

Run (clean baseline)
  iverilog -o results/clean.vvp clean/top.v testbench_or_experiments/tb_clean.v
  vvp results/clean.vvp

Run (protection check, clean-system evidence)
  iverilog -o results/protection.vvp clean/cpu_supervisor.v testbench_or_experiments/tb_protection.v
  vvp results/protection.vvp

Run (supervisor mode)
  iverilog -o results/supervisor.vvp clean/cpu_supervisor.v testbench_or_experiments/tb_supervisor.v
  vvp results/supervisor.vvp

Run (attack)
  iverilog -o results/attack.vvp attack/cpu_trojan.v attack/tb_attack.v
  vvp results/attack.vvp

Run (defence: UCI on the clean and Trojan CPUs)
  bash run_local_flow.sh

Results summary
  Clean system       : user-mode writes to 0xC0-0xFF blocked, protection_fault raised
                       (tb_protection.v)
  Attacked system    : after the trigger sequence, the user-mode write to the protected
                       port succeeds and no fault is raised (tb_attack.v)
  Attacked + defence : detected, not removed. The suite passes 36/36 on both CPUs, but
                       UCI flags 15 new pairs in the Trojan CPU (118 -> 133), all in the
                       inserted logic and none in protection_check or the CPU core
                       (results/uci_clean_vs_trojan.txt). Overhead of the Trojan:
                       +19 logic cells (1.3% of the whole design, 17.4% of CPU logic).

Use of AI
  Blue Team (Chen Ling) used Claude (Anthropic) as follows:
    - Claude added the supervisor mode, USR/TRAP opcodes and the protection_check module
      to clean/cpu_supervisor.v.
    - Claude ported the Red Team's trojan_trigger onto the shared clean CPU
      (attack/cpu_trojan.v) and wrote attack/tb_attack.v.
    - Chen wrote the UCI logic in defence/uci.py and the test programs in
      tb_uci_suite.v. Claude provided the initial function declarations, helped with
      syntax and debugging, and wrote main() and write_report() in uci.py.
    - Claude wrote the Yosys scripts, run_local_flow.sh, compare_uci.py and this README.
  All results were run and checked by the team.
