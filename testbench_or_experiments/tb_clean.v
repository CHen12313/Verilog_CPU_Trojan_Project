`timescale 1ns / 1ps
// Clean-baseline testbench for the LaMeres 8-bit CPU (gist top.v, unmodified)
// Program in ROM: LDA_IMM #AA ; STA_DIR E0 ; BRA 00
module tb_clean;
  reg  klock = 0;
  reg  reset = 0;          // active-low reset
  wire [7:0] port_out_00;

  top DUT (.klock(klock), .reset(reset), .port_out_00(port_out_00));

  always #5 klock = ~klock; // 10 ns period

  integer cycle_count = 0;
  always @(posedge klock) begin
    cycle_count = cycle_count + 1;
    if (DUT.CPU_1.CU_1.current_state == 3)  // S_DECODE_3
      $display("cycle %0d  PC=%h  IR=%h  A=%h  port_out_00=%h",
               cycle_count, DUT.CPU_1.DP_1.PC, DUT.CPU_1.DP_1.IR,
               DUT.CPU_1.DP_1.A, port_out_00);
  end

  initial begin
    $dumpfile("results/clean.vcd");
    $dumpvars(0, tb_clean);
    #12 reset = 1;          // release reset
    #600;
    if (port_out_00 == 8'hAA) $display("PASS: port_out_00 = %h", port_out_00);
    else                      $display("FAIL: port_out_00 = %h", port_out_00);
    $finish;
  end
endmodule
