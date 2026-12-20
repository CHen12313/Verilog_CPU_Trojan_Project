"""
UCI (Unused Circuit Identification), after Hicks et al., IEEE S&P 2010.

Pipeline
  1. yosys -q defence/export_netlist.ys            -> defence/build/netlist.{json,v}
  2. iverilog/vvp the NETLIST with the verification tests (dump ALL signals)
                                                    -> results/uci_<name>.vcd
  3. python3 defence/uci.py defence/build/netlist.json results/uci_<name>.vcd <testbench_module>
                                                    -> results/uci_flagged_pairs.txt

Algorithm (paper section IV, simplified to Level 2)
  a. Build data-flow pairs (source bit -> sink bit) from every combinational cell.
  b. For every pair, compare source and sink at every clock cycle of every test.
     If they EVER differ, the logic between them did something -> drop the pair.
  c. Pairs that survive are "unused circuits": flag them.

Design decisions (put these in the report)
  - Only the CPU side is analysed: modules memory, rom_128x8_sync, rw_96x8_sync are
    skipped (they model off-chip memory; their address decoders would flood the list).
  - Mux select inputs (port S of $mux / $pmux) are excluded, as in the paper.
  - Pairs stop at flip-flops: only combinational cells produce pairs. A D->Q pair
    would compare values one cycle apart, which is meaningless.
  - Pairs are bit-level and bit-ALIGNED, not every input bit to every output bit
    (otherwise unrelated bits that happen to match get flagged). Rules below.
  - Values are sampled on the falling clock edge (signals are stable there),
    only after reset is released.
"""

import json
import sys
from collections import defaultdict
import re
from vcdvcd import VCDVCD   # pip3 install vcdvcd


MEMORY_MODULES = {"memory", "rom_128x8_sync", "rw_96x8_sync"}

SEQUENTIAL_CELL_TYPES = {"$dff", "$adff", "$dffe", "$adffe", "$sdff", "$dlatch", "$aldff"}

# Cells whose output bit i depends only on input bit i of each data input
BITWISE_CELL_TYPES = {"$and", "$or", "$xor", "$xnor", "$not", "$mux", "$pos"}



# --------------------------------------------------------------------------
# Yosys JSON netlist: what you need to know
# --------------------------------------------------------------------------
# netlist = json.load(open(path))
# netlist["modules"] is a dict:   module_name -> module_data
#
# module_data["attributes"].get("top")       -> truthy for the top module
# module_data["netnames"]  is a dict:  wire_name -> {"bits": [12, 13, ...], "hide_name": 0 or 1}
#     bits are INTEGER ids, unique inside that module only. bits[0] is bit 0 (LSB).
#     A bit can also be the STRING "0", "1" or "x": a constant, never a signal.
#     hide_name == 0 -> a name from the Verilog source (prefer these for reports).
#     One bit id can appear under several names (e.g. a port and an alias).
# module_data["cells"] is a dict:  cell_name -> cell_data
#     cell_data["type"]             "$and", "$mux", "$eq", "$dff", ... or a MODULE NAME
#                                   if the cell is a submodule instance (e.g. "cpu")
#     cell_data["port_directions"]  port_name -> "input" | "output"
#     cell_data["connections"]      port_name -> [bit ids]   (same order: LSB first)
#
# Common cell ports:   A, B (inputs)  Y (output)
#   $mux:  A (when S=0), B (when S=1), S (select), Y
#   $pmux: A (default), B (all cases concatenated, width = n_cases * width(Y)), S, Y
#   $dff/$adff: CLK, D, Q (+ ARST)
#
# Example: loop over the cells of one module
#   for cell_name, cell in netlist["modules"]["protection_check"]["cells"].items():
#       print(cell_name, cell["type"], cell["connections"])


# --------------------------------------------------------------------------
# vcdvcd: what you need to know
# --------------------------------------------------------------------------
# vcd = VCDVCD("results/uci_clean.vcd")
# vcd.references_to_ids   dict whose KEYS are the full signal names, e.g.
#     "tb_uci_suite.DUT.CPU_1.CU_1.current_state[7:0]"   (vector: has [msb:lsb])
#     "tb_uci_suite.DUT.supervisor_mode"                  (1-bit: no brackets)
# signal = vcd["tb_uci_suite.DUT.supervisor_mode"]   (use the exact key)
# signal[time]      -> value string at that time, e.g. "1", "0", "x", or "1011"
#                      Vector strings are MSB first and LEADING ZEROS ARE DROPPED:
#                      an 8-bit value 0x05 comes back as "101". Pad it:
#                          value = value.zfill(width)
#                      then bit i is  value[width - 1 - i]
# signal.tv         -> list of (time, value) change events, useful for the clock:
#                      falling edges are the times where the clock value is "0"


def load_netlist(netlist_path) -> dict|None:
    """Return the Yosys JSON as a dict."""
    try:
        with open(netlist_path) as file:
            text = file.read()
    except FileNotFoundError:
        return None
    
    return json.loads(text)

def find_top_module(netlist: dict) -> str:
    """Return the name of the module whose attributes mark it as top."""
    for module_name, module_data in netlist["modules"].items():
        if module_data["attributes"].get("top"):   # "000...0001" string: truthy
            return module_name
    raise ValueError("no module is marked as top in the netlist")
    

def build_instance_paths(netlist: dict[str, dict], top_module: str, testbench_module):
    """
    Map every module name to its hierarchical path in the VCD.
      top              -> "<testbench_module>.DUT"
      cpu              -> "<testbench_module>.DUT.CPU_1"
      control_unit     -> "<testbench_module>.DUT.CPU_1.CU_1"   ...
    A cell whose "type" is another module's name is an instance of it; the cell
    name is the instance name (strip a leading backslash if Yosys added one).
    Each module is instantiated exactly once in this CPU, so a dict is enough.
    """
    module_to_path = {top_module: testbench_module + ".DUT"}

    def _visit(module_name: str, module_path: str):
        for cell_name, cell_data in netlist["modules"][module_name]["cells"].items():
            if cell_data["type"] in netlist["modules"]:
                child_path =  module_path + "." + cell_name.lstrip("\\")
                module_to_path[cell_data["type"]] = child_path
                _visit(cell_data["type"], child_path)

    _visit(top_module, module_to_path[top_module])

    return module_to_path


def build_bit_names(netlist: dict[str, dict]):
    """
    Map (module_name, bit_id) -> (wire_name, bit_index, wire_width).
    When a bit has several names, prefer a real Verilog name over an internal
    _N_ name made by 'rename -enumerate'; between two real names, the first one wins.
    Internal names are kept when they are the only name (UCI needs those wires).
    Skip constant bits (strings).
    """
    bit_names = {}
    modules: dict[str, dict] = netlist["modules"]

    def _is_internal_name(wire_name):
        return re.fullmatch(r"_\d+_", wire_name) is not None

    def _write_allowed(module_name, bit, wire_name):
        """
        write allowed when nothing exists, or when: \n
        something does exist & is an internal name & new wire name is not an internal name
        """
        wire_name_entry: tuple = bit_names.get((module_name, bit))
        nothing_exists_yet: bool = wire_name_entry is None
        exists_and_internal_name: bool = wire_name_entry is not None and _is_internal_name(wire_name_entry[0])
        return nothing_exists_yet or (exists_and_internal_name and not _is_internal_name(wire_name))

    for module_name, module_data in modules.items():
        netnames: dict[str, dict] = module_data["netnames"]
        for wire_name, data in netnames.items():
            bits = data["bits"]
            for i, bit in enumerate(bits):
                if not isinstance(bit, int): continue
                if _write_allowed(module_name, bit, wire_name):
                    bit_names[(module_name, bit)] = (wire_name, i, len(bits))

    return bit_names


def build_dataflow_pairs(netlist):
    """
    Return a set of (module_name, source_bit_id, sink_bit_id).

    Skip:
      - modules in MEMORY_MODULES
      - cells that are submodule instances (type is a module name)
      - cells in SEQUENTIAL_CELL_TYPES
      - port S of $mux and $pmux
      - constant bits

    Alignment rules (input port bit i -> which output bits):
      - BITWISE_CELL_TYPES                 -> output bit i only
      - $pmux port A                       -> output bit i only
      - $pmux port B (cases concatenated)  -> output bit (i % output_width)
      - $add, $sub                         -> output bits i and above (carry flows up)
      - everything else ($eq, $logic_and, $reduce_or, $ge, ...)
                                           -> every output bit
    """
    dataflow_pairs = set()

    def _target_output_bits(cell_type: str, port_name: str, bit_index: int, output_bits: list) -> list:
        """
        Which output bits can input bit number bit_index of port_name affect?
        Return a list of output bit ids (some may be constant strings: the caller skips those).

        Examples (output_bits = the cell's Y bits, LSB first):
          "$and", "A", 2, [10, 11, 12, 13]          -> [12]               (bitwise: same position)
          "$pmux", "B", 9, [10, 11, 12, 13, 14, 15, 16, 17]
                                                    -> [11]               (9 % 8 = 1)
          "$add", "A", 2, [10, 11, 12, 13]          -> [12, 13]           (position 2 and above)
          "$eq", "A", 5, [53]                       -> [53]               (every output bit)
        Careful: a bitwise input can be WIDER than the output; then the extra bits affect nothing.
        """
        match cell_type:
            case "$pmux":
                if port_name == "A":
                    return [output_bits[bit_index]] if bit_index < len(output_bits) else []
                elif port_name == "B":
                    return [output_bits[bit_index % len(output_bits)]]
                else:
                    return []

            case "$add" | "$sub":
                return output_bits[bit_index:]

            case _ if cell_type in BITWISE_CELL_TYPES:      #$and, $or, $mux, $not, ...: same position only
                return [output_bits[bit_index]] if bit_index < len(output_bits) else []

            case _:                                         #$eq, $ge, $logic_*, ...: every output bit
                return output_bits

    modules: dict = netlist["modules"]
    for module_name, module_data in modules.items():
        if module_name in MEMORY_MODULES:
            continue
        cells: dict[str, dict] = module_data["cells"]

        for cell_name, cell_data in cells.items():
            cell_type: str = cell_data["type"]
            if cell_type in modules or cell_type in SEQUENTIAL_CELL_TYPES:
                continue                       #submodule instance or flip-flop: no pairs

            port_directions: dict = cell_data["port_directions"]
            connections: dict = cell_data["connections"]

            output_bits = [bit
                           for port_name, bits in connections.items()
                           if port_directions[port_name] == "output"
                           for bit in bits]

            for port_name, input_bits in connections.items():
                if port_directions[port_name] != "input":
                    continue
                if cell_type in ("$mux", "$pmux") and port_name == "S":
                    continue                   #mux select lines are excluded (as in the paper)

                for bit_index, source_bit in enumerate(input_bits):
                    if not isinstance(source_bit, int):
                        continue               #constant input bit

                    for sink_bit in _target_output_bits(cell_type, port_name, bit_index, output_bits):
                        if isinstance(sink_bit, int):
                            dataflow_pairs.add((module_name, source_bit, sink_bit))

    return dataflow_pairs


def build_vcd_lookup(vcd: VCDVCD):
    """
    Map a full signal name WITHOUT the [msb:lsb] suffix to the exact VCD key,
    e.g. "tb.DUT.CPU_1.PC" -> "tb.DUT.CPU_1.PC[7:0]".
    """
    lookup = {}
    references: dict[str, str] = vcd.references_to_ids
    for vcd_key in references.keys():
        split_parts = vcd_key.rsplit("[", 1)
        if len(split_parts) == 2 and ":" in split_parts[1]:
            lookup_key = split_parts[0]      # vector: strip the trailing [msb:lsb]
        else:
            lookup_key = vcd_key             # 1-bit signal: the name is already the key
        lookup[lookup_key] = vcd_key
    return lookup


def sample_times(vcd, testbench_module):
    """
    Times (ps) at which to compare pairs: every falling edge of <testbench_module>.klock
    while <testbench_module>.reset is released ('1', active-low). Falling edges are used
    because all signals are stable there; cycles inside reset pulses are not part of a test.
    """
    
    clock_signal = vcd[testbench_module + ".klock"]    # "tb_uci_suite.klock"
    reset_signal = vcd[testbench_module + ".reset"]    # "tb_uci_suite.reset"
    output_times = []
    for signal_sample in clock_signal.tv:
        if signal_sample[1] == "0":
            time = signal_sample[0]
            if reset_signal[time] == "1":
                output_times.append(time)
    return output_times

def bit_value(signal, bit_index, wire_width, time):
    """Value ('0', '1', 'x', 'z') of one bit of a signal at a time."""
    value: str = signal[time]
    pad_length = wire_width - len(value)
    # VCD drops leading digits: extend with the leftmost character if it is x or z, else with 0
    if value[0] == "x":
        value = "x" * pad_length + value

    elif value[0] == "z":
        value = "z" * pad_length + value

    else:
        value = "0" * pad_length + value

    return value[wire_width - 1 - bit_index]


def filter_pairs(dataflow_pairs: set[tuple], bit_names: dict, module_to_path: dict, vcd: VCDVCD, vcd_lookup: dict, times):
    """
    Return the pairs that SURVIVE: source bit == sink bit at every sample time.
    Also count pairs whose signals are missing from the VCD and print a warning
    (if that number is not 0, the testbench did not dump everything or a name
    mapping is wrong).
    """
    surviving_pairs = []
    missing_signal_count = 0
    for pair in dataflow_pairs:
        module, source_bit, sink_bit = pair
        source_bit_name_entry = bit_names.get((module, source_bit))
        sink_bit_name_entry = bit_names.get((module, sink_bit))

        if source_bit_name_entry is None or sink_bit_name_entry is None:
            missing_signal_count += 1
            continue

        source_bit_signal_name, source_bit_index, source_wire_width = source_bit_name_entry
        sink_bit_signal_name, sink_bit_index, sink_wire_width = sink_bit_name_entry

        source_module_path = module_to_path[module] + "." + source_bit_signal_name
        sink_module_path = module_to_path[module] + "." + sink_bit_signal_name

        if source_module_path not in vcd_lookup or sink_module_path not in vcd_lookup:
            missing_signal_count += 1
            continue

        source_vcd_signal_key = vcd_lookup[source_module_path]
        sink_vcd_signal_key = vcd_lookup[sink_module_path]

        source_signal = vcd[source_vcd_signal_key]
        sink_signal = vcd[sink_vcd_signal_key]

        drop = False
        for time in times:
            source_value = bit_value(source_signal, source_bit_index, source_wire_width, time)
            sink_value = bit_value(sink_signal, sink_bit_index, sink_wire_width, time)

            if source_value != sink_value:
                drop = True
                break

        if drop:
            continue    #the logic between them did something during the tests: not flagged

        surviving_pair = (module, source_bit, sink_bit)

        surviving_pairs.append(surviving_pair)

    return surviving_pairs, missing_signal_count


def write_report(surviving_pairs, bit_names, report_path, header_lines=()):
    """
    One line per flagged pair, readable, sorted by module, e.g.
        protection_check  write_request[0]  ->  write_allowed[0]
    Then a summary grouped by wire pair (e.g. "B -> _1_ : 8 bits"), easier to read
    than bit by bit. Finish with a per-module count. This file is evidence for the report.
    header_lines: optional lines written at the top (inputs, counts) so the file
    records how it was produced.
    """
    def _bit_label(module, bit):
        wire_name, bit_index, wire_width = bit_names[(module, bit)]
        return f"{wire_name}[{bit_index}]" if wire_width > 1 else wire_name

    def _sort_key(pair):
        module, source_bit, sink_bit = pair
        source_name, source_index, _ = bit_names[(module, source_bit)]
        sink_name, sink_index, _ = bit_names[(module, sink_bit)]
        return (module, source_name, source_index, sink_name, sink_index)

    sorted_pairs = sorted(surviving_pairs, key=_sort_key)

    pairs_per_module = defaultdict(int)
    bits_per_wire_pair = defaultdict(int)
    for module, source_bit, sink_bit in sorted_pairs:
        pairs_per_module[module] += 1
        source_name = bit_names[(module, source_bit)][0]
        sink_name = bit_names[(module, sink_bit)][0]
        bits_per_wire_pair[(module, source_name, sink_name)] += 1

    module_column_width = max((len(module) for module in pairs_per_module), default=6)

    with open(report_path, "w") as report_file:
        report_file.write("UCI flagged pairs (source and sink equal at every sample time)\n")
        for line in header_lines:
            report_file.write(line + "\n")

        report_file.write("\n== Flagged pairs, bit by bit ==\n")
        for module, source_bit, sink_bit in sorted_pairs:
            report_file.write(f"{module:<{module_column_width}}  "
                              f"{_bit_label(module, source_bit):<24}  ->  "
                              f"{_bit_label(module, sink_bit)}\n")

        report_file.write("\n== Grouped by wire pair ==\n")
        for (module, source_name, sink_name), bit_count in sorted(bits_per_wire_pair.items()):
            report_file.write(f"{module:<{module_column_width}}  "
                              f"{source_name:<24}  ->  {sink_name:<24}  {bit_count} bit pair(s)\n")

        report_file.write("\n== Flagged pairs per module ==\n")
        for module in sorted(pairs_per_module):
            report_file.write(f"{module:<{module_column_width}}  {pairs_per_module[module]}\n")
        report_file.write(f"{'total':<{module_column_width}}  {len(sorted_pairs)}\n")


def main():
    if len(sys.argv) != 4:
        print("usage: python3 defence/uci.py <netlist.json> <run.vcd> <testbench_module>")
        sys.exit(1)
    netlist_path, vcd_path, testbench_module = sys.argv[1:]
    report_path = "results/uci_flagged_pairs.txt"

    # 1. Circuit structure
    netlist = load_netlist(netlist_path)
    top_module = find_top_module(netlist)
    module_to_path = build_instance_paths(netlist, top_module, testbench_module)
    bit_names = build_bit_names(netlist)
    dataflow_pairs = build_dataflow_pairs(netlist)

    # 2. Simulation recording
    vcd = VCDVCD(vcd_path)
    vcd_lookup = build_vcd_lookup(vcd)
    times = sample_times(vcd, testbench_module)

    # 3. UCI filter
    surviving_pairs, missing_signal_count = filter_pairs(
        dataflow_pairs, bit_names, module_to_path, vcd, vcd_lookup, times)

    summary_lines = [
        f"netlist:            {netlist_path}",
        f"vcd:                {vcd_path}",
        f"testbench module:   {testbench_module}",
        f"data-flow pairs:    {len(dataflow_pairs)}",
        f"sample times:       {len(times)}",
        f"flagged pairs:      {len(surviving_pairs)}",
        f"missing signals:    {missing_signal_count}",
    ]
    for line in summary_lines:
        print(line)
    if missing_signal_count:
        print(f"WARNING: {missing_signal_count} pair(s) could not be found in the VCD: "
              "check the testbench dumps everything and the netlist matches the VCD")

    # 4. Report
    write_report(surviving_pairs, bit_names, report_path, summary_lines)
    print(f"report written to {report_path}")


if __name__ == "__main__":
    main()
