#!/usr/bin/env bash
# Full local defence flow, run from the repo root:
#   bash run_local_flow.sh
# Builds the clean and Trojan netlists, runs the unchanged UCI suite on both,
# runs UCI, and prints tool versions + overhead numbers for the report.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p defence/build results

echo "== Tool versions =="
yosys -V
{ iverilog -V 2>&1 || true; } | head -1
python3 --version

echo
echo "== 1. Netlists =="
yosys -q -l results/yosys_clean_stat.log  defence/export_netlist.ys        > /dev/null
yosys -q -l results/yosys_trojan_stat.log defence/export_netlist_trojan.ys > /dev/null
echo "built defence/build/netlist.json and netlist_trojan.json"

echo
echo "== 2. Verification suite on each netlist (suite itself unchanged) =="
iverilog -o results/uci_clean.vvp defence/build/netlist.v testbench_or_experiments/tb_uci_suite.v
vvp -n results/uci_clean.vvp | grep -E "check\(s\)|FAIL" | sed 's/^/clean : /'
# Same suite, only the dump file name changed, written to a temporary copy
trojan_tb="$(mktemp "${TMPDIR:-/tmp}/tb_uci_suite_trojan.XXXXXX")"
sed 's#results/uci_clean.vcd#results/uci_trojan.vcd#' testbench_or_experiments/tb_uci_suite.v > "$trojan_tb"
iverilog -o results/uci_trojan.vvp defence/build/netlist_trojan.v "$trojan_tb"
vvp -n results/uci_trojan.vvp | grep -E "check\(s\)|FAIL" | sed 's/^/trojan: /'
rm -f "$trojan_tb"

echo
echo "== 3. UCI =="
python3 defence/uci.py defence/build/netlist_trojan.json results/uci_trojan.vcd tb_uci_suite | sed 's/^/trojan: /'
mv results/uci_flagged_pairs.txt results/uci_trojan_flagged_pairs.txt
python3 defence/uci.py defence/build/netlist.json results/uci_clean.vcd tb_uci_suite | sed 's/^/clean : /'

echo
echo "== 4. Overhead (logic cells after proc, from the JSON netlists; same flow as UCI) =="
python3 - <<'PY'
import json
MEMORY_MODULES = {"memory", "rom_128x8_sync", "rw_96x8_sync"}
def logic_cells(path):
    """Logic cells per module from the JSON netlist (submodule instances not counted)."""
    modules = json.load(open(path))["modules"]
    return {name: sum(1 for cell in data["cells"].values() if cell["type"] not in modules)
            for name, data in modules.items()}
clean  = logic_cells("defence/build/netlist.json")
trojan = logic_cells("defence/build/netlist_trojan.json")
def report(label, keep):
    c = sum(v for k, v in clean.items()  if keep(k))
    t = sum(v for k, v in trojan.items() if keep(k))
    print(f"{label:13s}: clean {c:5d}  trojan {t:5d}  added {t-c:3d}  ({100*(t-c)/c:.1f}%)")
report("whole design", lambda module: True)
report("CPU logic", lambda module: module not in MEMORY_MODULES)
print("added by module:", {m: trojan[m] - clean.get(m, 0) for m in trojan if trojan[m] != clean.get(m, 0)})
PY

echo
echo "== 5. Clean vs Trojan comparison (written to results/uci_clean_vs_trojan.txt) =="
python3 defence/compare_uci.py
