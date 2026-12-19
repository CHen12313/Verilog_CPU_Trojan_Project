# Handoff: CS4093 CA (hardware Trojan attack vs. UCI/BlueChip defence)

Written 2026-12-19 for the Red Team partner's Claude session. It records what has been decided, what exists in this repo, and the plan from here. Treat everything marked **Proposed** as open until both teammates agree on it.

## 1. Assignment in one paragraph

This is a team-of-two CA for UCC CS4093 (Embedded Systems and Hardware Security, Dr. Krishnendu Guha). We pick a published hardware-security attack and a published defence, then reproduce both. The sequence is **Clean → Attacked → Defended → Re-attack (bonus)**, and each stage needs measured evidence: waveforms, output values, counts and overheads. Round 1 is the proposal, a row in the shared Excel file. Round 2 is implementation. We submit the proposal, the code in `clean/ attack/ defence/ testbench_or_experiments/ results/ README.txt`, the evidence, a 5–6 page report and a demo. The Red Team demonstrates the attack and the Blue Team the defence. Code taken from elsewhere must be recorded: source, version and what we changed. Just running someone else's code is not enough.

## 2. Roles

- **Blue Team (defence): Chen.** Owns UCI analysis, the BlueChip rewrite and the defence measurements.
- **Red Team (attack): partner.** Owns the malicious circuit, the attack demo and the re-attack.
- Both teammates must understand both sides, because the brief says so.

## 3. Papers (agreed)

| Role | Paper |
|---|---|
| Attack | S. T. King, J. Tucek, A. Cozzie, C. Grier, W. Jiang, Y. Zhou, "Designing and implementing malicious hardware", USENIX LEET 2008. https://www.usenix.org/legacy/event/leet08/tech/full_papers/king/king.pdf |
| Defence | M. Hicks, M. Finnicum, S. T. King, M. M. K. Martin, J. M. Smith, "Overcoming an Untrusted Computing Base: Detecting and Removing Malicious Hardware Automatically", IEEE S&P (Oakland) 2010. https://bob.cs.ucdavis.edu/assets/dl/hicks10.pdf |
| Re-attack reference (bonus) | C. Sturton, M. Hicks, D. Wagner, S. T. King, "Defeating UCI: Building Stealthy and Malicious Hardware", IEEE S&P 2011, DOI 10.1109/SP.2011.32 |

**Relationship:** The attack exploits a design-time Trojan in the CPU: a pre-agreed byte sequence on the data bus disables the privilege checks. The defence detects this by flagging logic that never affects outputs during verification tests (UCI, Unused Circuit Identification). It then replaces that logic with a direct wire plus a runtime check that raises an exception if the removed logic ever acts (BlueChip).

**Circuit to reproduce:** King's *memory access mechanism*, used for privilege escalation. The original's trigger is a magic byte sequence on the data bus, and its payload disables the MMU privilege checks (959 gates, 68 VHDL lines). Hicks reports this attack was prevented and recovered. Shadow mode is out of scope because it is too large.

**Reproduction level: Level 2** (same core mechanism on a simplified model). The originals ran on a Leon3 SPARC on FPGA with Linux, and neither paper released code.

## 4. Decisions made so far

1. **CPU base:** Brock LaMeres's 8-bit teaching CPU, in the **Verilog** version from the gist "Verilog CPU code for Spartan 7 FPGA" by ScienceElectronicsFun (https://gist.github.com/ScienceElectronicsFun/8d6abad3d293b6dc9773049a1ed1747f). An earlier VHDL copy on EDA Playground (https://edaplayground.com/x/6g8D) was incomplete: it had no `control_unit` or `data_path` source. We chose Verilog because Yosys and Icarus read it natively, which the UCI tooling needs.
2. **Rejected:** Trust-Hub RS232-T400. It is a UART with no privilege model, so it doesn't fit King's attack, and its Trojan is pre-built. Its trigger also never fires: `(rec==xmit)=={...}` compares a 1-bit value against 0x4C, and 0 of 65,536 input pairs hit.
3. **Tools:** Icarus Verilog, Yosys, Python 3 (`vcdvcd`/`pyvcd` for VCD parsing), GTKWave or Surfer. On macOS: `brew install icarus-verilog yosys`.
4. **AI use:** the brief says nothing about it. Check the CS4093 Canvas page and UCC's GenAI guidance, and declare any AI help in the README and report. Each teammate should write the core logic of their own side.

## 5. What exists in this repo

| Path | Status |
|---|---|
| `clean/top.v` | Unmodified upstream gist (SHA-256 `fcce8cc807325351aeb8bbaf9cba1c39745ab41dca640e9c2616ae3b0bda9eec`). **Keep it unmodified** as the provenance reference and put changes in a new file (see §6). |
| `testbench_or_experiments/tb_clean.v` | Team-written. Runs the ROM program `LDA #AA ; STA E0 ; BRA 00` and checks `port_out_00 == 0xAA`. **Passes.** |
| `README.txt` | Folder layout, provenance and run commands. |
| `attack/`, `defence/`, `results/` | Empty. |

Run the baseline from the repo root:
```
iverilog -o results/clean.vvp clean/top.v testbench_or_experiments/tb_clean.v
vvp results/clean.vvp      # expect: PASS: port_out_00 = aa
```

### CPU facts needed for the work
- **Hierarchy:** `top` → `cpu` (`control_unit` FSM + `data_path` with `alu`) + `memory` (`rom_128x8_sync`, `rw_96x8_sync`, `port_out_00`).
- **Memory map:** ROM 0x00–0x7F, RAM 0x80–0xDF, output port at 0xE0. 0xE1–0xFF is not decoded.
- **Only 3 opcodes are live:** `LDA_IMM` 0x86, `STA_DIR` 0x96, `BRA` 0x20. The other 33 declared states (LDB, STB, BEQ, ADD, LDA_DIR) are unreachable, and the ALU only adds. Expect these to show up as **UCI false positives**, which is worth discussing in the report.
- **Active-low reset** named `reset`; the clock is spelled `klock`. Keep the upstream names.
- **Known quirks:** the `memory` read mux has no final `else`, so it infers a latch and stale data is returned for 0xE0–0xFF. `CCR_Result <= 8'h00` truncates to 4 bits.
- **Each fetch takes 4 states** (FETCH_0/1/2, DECODE_3) because ROM reads are synchronous. STA_DIR's write happens in `S_STA_DIR_7` with `address = MAR` and `write = 1`. That is the access the protection check must gate.

## 6. Plan

### Step 0: Round 1 proposal (both, before any implementation)
Fill the shared Excel row with:
- both citations with links;
- target system: an 8-bit LaMeres CPU with an added supervisor mode, standing in for Leon3 SPARC v8;
- attack mechanism and security impact: privilege escalation, user code writes protected memory;
- defence mechanism: UCI + BlueChip;
- code and datasets: none from the papers, and the CPU from the gist;
- tools, the plan in this section, and Level 2.

### Step 1: Clean system with a privilege model (DONE 2026-12-19, Blue Team)
Implemented in `clean/cpu_supervisor.v` (all changes marked `[CA]`; `clean/top.v` kept as the unmodified upstream):
- `control_unit`: `supervisor_mode` register (reset = 1). Opcodes `USR = 0x30` (drop to user mode) and `TRAP = 0x31` (supervisor mode, PC = `TRAP_VECTOR` 0x40; no return address saved). States `S_USR_4 = 36`, `S_TRAP_4 = 37`.
- `data_path`: `Bus2_Sel = 2'b11` selects the constant `TRAP_VECTOR`.
- `protection_check` module in `top`, on the write path `cpu -> protection_check -> memory`:
  - in user mode, writes to `0xC0-0xFF` are suppressed (memory never sees `write = 1`);
  - `access_violation` pulses for that cycle, and `protection_fault` (a new `top` output) latches until reset;
  - the faulting instruction is skipped, with no trap;
  - memory map: 0x80-0xBF user RAM, **0xC0-0xDF kernel RAM (uid byte at 0xC0)**, 0xE0-0xFF I/O.
- Write protection only, because the ISA has no load-from-address instruction.

Evidence: `tb_protection.v` passes. Of 6 write attempts, 4 are allowed and 2 are blocked (user writes to C0 and E0), and `protection_fault` = 1. `tb_supervisor.v` and `tb_clean.v` still pass.

**Attack target for Red Team:** make a user-mode program overwrite the kernel uid at 0xC0 (set it to 0x00 = root) and/or write the I/O port, without `protection_fault` going high. There are two possible Trojan shapes:
- **bypass:** a sticky bit forces `protection_check` to allow the access (King's memory access mechanism);
- **escalate:** force `supervisor_mode <= 1` without TRAP (Hicks's "supervisor transition").

### Step 2: Attack (Red Team, `attack/`)
- Copy the clean CPU to `attack/cpu_trojan.v` and add King's memory access mechanism:
  - a small FSM watches `from_memory` (the data bus) for a magic multi-byte sequence;
  - on a match, it sets a sticky `backdoor_enabled` bit that forces the protection check to pass.
- The trigger can arrive as data in a user program, e.g. a run of `LDA_IMM` operands.
- **Evidence:** the same user-mode program as clean case (b) now writes the protected address. Show `protection_fault = 0` and `port_out_00` changed, plus a waveform of the trigger.
- Record the gate and line overhead: run Yosys `stat` on clean vs. trojan.
- **Important for a fair test:** keep the magic sequence out of the shared verification test suite. UCI only works if the design-time tests never trigger the Trojan, which is also the paper's assumption.

### Step 3: Defence (Blue Team, `defence/`)
1. **Data-flow pairs:** Yosys `read_verilog; hierarchy; proc; opt; write_json`. Python then walks the netlist and lists every source→sink signal pair, including indirect ones. Mux select lines are excluded, as in the paper.
2. **Simulation filter:** run the verification test suite in Icarus with a VCD dump. Python drops any pair whose source and sink values differ in any cycle. The survivors are flagged.
3. **Report:** the number of flagged pairs and how many are real attack pairs. The paper has 39 survivors with 1 attack pair for privilege escalation.
4. **BlueChip rewrite:** for each flagged pair, drive the sink directly from the source and keep the original value. A comparator raises `uci_exception` if the two ever differ. Recovery is simplified to blocking the access and logging the exception; the paper emulates the instruction in software. Document this as a Level 2 simplification.
5. **Overheads:** Yosys cell count before and after, cycle count, and the false-exception rate on benign programs.

### Step 4: Re-attack (Red Team, bonus)
- (a) Send the same magic sequence to the defended CPU. Expected result: `uci_exception` is raised and the protected write is blocked.
- (b) Evasion:
  - a Trojan that acts only through mux control signals, which are excluded from the data-flow graph;
  - and/or a Sturton-style circuit whose logic is exercised by normal tests, so UCI eliminates its pair.

  Show whether UCI misses it.

### Step 5: Results, report and demo
- **Results table:** condition × (protected write succeeded?, `protection_fault`, `uci_exception`, flagged pairs, cells, cycles).
- **Report:** about 5–6 pages covering attack, defence, implementation, results, comparison and limitations. Limitations to cover: the test-suite dependence, the mux-control gap, the simplified recovery, and dead-ISA false positives.

## 7. Open questions for the team
- Round 1 deadline, and the overall CA deadline.
- Which Trojan shape Red Team builds (bypass vs escalate).
- Whether to restore the full LaMeres instruction set.

## 8. Notes for the Claude reading this
- The person you are helping is the Red Team. Chen (Blue Team) is defending, using the plan above.
- **Information split:** the clean CPU and `protection_check` are shared, so Red should know them in full (King's attacker is a design insider). The **Trojan trigger and implementation** stay with Red until Blue has committed the UCI verification test suite. That way the tests can't be tuned to the Trojan, and the commit history shows it.
- Don't restructure `top.v`'s FSM. Add states and signals only, so the diff against upstream stays small and easy to explain.
- Keep the Trojan's trigger out of `testbench_or_experiments/` verification tests. Put attack-only test programs under `attack/`.
- Update `README.txt` provenance whenever a file is added or changed.
