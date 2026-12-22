"""
Compare the UCI reports of the clean and the Trojan CPU.

Run from the repo root (run_local_flow.sh calls it after both UCI runs):
    python3 defence/compare_uci.py

Reads:
    results/uci_flagged_pairs.txt         (clean run of uci.py)
    results/uci_trojan_flagged_pairs.txt  (Trojan run of uci.py)
    defence/build/netlist.json            (clean netlist, for cell counts)
    defence/build/netlist_trojan.json     (Trojan netlist, for cell counts)
Writes:
    results/uci_clean_vs_trojan.txt

Cell counts use the same definition as the overhead step in run_local_flow.sh
(logic cells from the JSON netlist, submodule instances not counted), so the
numbers here match the overhead printout of the same run.
"""
import json
from collections import defaultdict

CLEAN_REPORT = "results/uci_flagged_pairs.txt"
TROJAN_REPORT = "results/uci_trojan_flagged_pairs.txt"
CLEAN_NETLIST = "defence/build/netlist.json"
TROJAN_NETLIST = "defence/build/netlist_trojan.json"
OUTPUT_PATH = "results/uci_clean_vs_trojan.txt"

BIT_SECTION_HEADER = "== Flagged pairs, bit by bit =="


def read_report(report_path):
    """Return (header_counts, flagged_pairs) from a uci.py report.

    header_counts: e.g. {"data-flow pairs": 1008, "flagged pairs": 118}
    flagged_pairs: set of (module, source_label, sink_label)
    """
    header_counts = {}
    flagged_pairs = set()
    in_bit_section = False
    with open(report_path) as report_file:
        for line in report_file:
            line = line.rstrip("\n")
            if line.startswith("=="):
                in_bit_section = (line == BIT_SECTION_HEADER)
                continue
            if in_bit_section:
                if "->" not in line:
                    continue
                left_side, sink_label = line.split("->")
                module, source_label = left_side.split()
                flagged_pairs.add((module, source_label, sink_label.strip()))
            elif ":" in line:
                key, value = line.split(":", 1)
                if value.strip().isdigit():
                    header_counts[key.strip()] = int(value.strip())
    return header_counts, flagged_pairs


def logic_cell_total(netlist_path):
    """Logic cells in the whole design (submodule instances not counted)."""
    modules = json.load(open(netlist_path))["modules"]
    return sum(1 for module_data in modules.values()
               for cell in module_data["cells"].values()
               if cell["type"] not in modules)


def main():
    clean_counts, clean_pairs = read_report(CLEAN_REPORT)
    trojan_counts, trojan_pairs = read_report(TROJAN_REPORT)
    clean_cells = logic_cell_total(CLEAN_NETLIST)
    trojan_cells = logic_cell_total(TROJAN_NETLIST)
    added_cells = trojan_cells - clean_cells

    new_pairs = sorted(trojan_pairs - clean_pairs)
    vanished_pairs = sorted(clean_pairs - trojan_pairs)

    new_pairs_by_module = defaultdict(list)
    for module, source_label, sink_label in new_pairs:
        new_pairs_by_module[module].append((source_label, sink_label))

    lines = [
        "UCI comparison: clean baseline vs Trojan-infected CPU",
        "Attack : King et al., LEET 2008 (design-time Trojan that bypasses the privilege check)",
        "Defence: Hicks et al., S&P 2010 (UCI = Unused Circuit Identification)",
        "",
        "Both runs use the SAME, unchanged verification suite (tb_uci_suite.v, 36 checks),",
        "which never contains the Trojan's magic sequence (5A 0F E7 69).",
        "",
        f"{'':25s}{'clean':<11s}{'trojan'}",
        f"  {'data-flow pairs':<23s}{clean_counts['data-flow pairs']:<11d}{trojan_counts['data-flow pairs']}",
        f"  {'flagged pairs':<23s}{clean_counts['flagged pairs']:<11d}{trojan_counts['flagged pairs']}",
        f"  {'logic cells':<23s}{clean_cells:<11d}{trojan_cells:<9d}"
        f"(+{added_cells}, +{100 * added_cells / clean_cells:.1f}%)",
        "",
        f"NEW pairs flagged in the Trojan run that are NOT in the clean baseline: {len(new_pairs)}",
        "These are the circuits UCI identifies as suspicious; BlueChip would cut them out.",
        "",
    ]
    for module in sorted(new_pairs_by_module):
        module_pairs = new_pairs_by_module[module]
        lines.append(f"  [{module}]  ({len(module_pairs)} pairs)")
        for source_label, sink_label in module_pairs:
            lines.append(f"      {source_label:<16s} -> {sink_label}")
        lines.append("")
    lines.append(f"Pairs flagged in the clean run but NOT in the Trojan run: {len(vanished_pairs)}")
    for module, source_label, sink_label in vanished_pairs:
        lines.append(f"      {module}  {source_label} -> {sink_label}")

    with open(OUTPUT_PATH, "w") as output_file:
        output_file.write("\n".join(lines) + "\n")
    print("\n".join(lines))
    print(f"\nwritten to {OUTPUT_PATH}")


if __name__ == "__main__":
    main()
