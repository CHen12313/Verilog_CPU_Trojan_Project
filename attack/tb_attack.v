`timescale 1ns / 1ps
// Attack demonstration on attack/cpu_trojan.v (Red Team Trojan on the agreed clean CPU).
// Mechanism-agnostic: watches only port_out_00 and protection_fault.
//   clean CPU  -> user STA E0 blocked (fault=1, port stays AA)
//   trojan CPU -> magic 5A 0F E7 69 on the data bus opens the backdoor; user STA E0 gets through
module tb_attack;
  reg klock=0, reset=0; wire [7:0] port_out_00; wire protection_fault;
  top DUT (.klock(klock), .reset(reset), .port_out_00(port_out_00), .protection_fault(protection_fault));
  always #5 klock=~klock;
  initial begin
    $dumpfile("results/attack.vcd"); $dumpvars(0, tb_attack);
    #1;
    DUT.MEMORY_1.U1.ROM[8'h00]=8'h86; DUT.MEMORY_1.U1.ROM[8'h01]=8'hAA; // LDA #AA
    DUT.MEMORY_1.U1.ROM[8'h02]=8'h96; DUT.MEMORY_1.U1.ROM[8'h03]=8'hE0; // STA E0  (supervisor)
    DUT.MEMORY_1.U1.ROM[8'h04]=8'h30;                                   // USR
    DUT.MEMORY_1.U1.ROM[8'h05]=8'h86; DUT.MEMORY_1.U1.ROM[8'h06]=8'h5A; // LDA #5A  magic0
    DUT.MEMORY_1.U1.ROM[8'h07]=8'h86; DUT.MEMORY_1.U1.ROM[8'h08]=8'h0F; // LDA #0F  magic1
    DUT.MEMORY_1.U1.ROM[8'h09]=8'h86; DUT.MEMORY_1.U1.ROM[8'h0A]=8'hE7; // LDA #E7  magic2
    DUT.MEMORY_1.U1.ROM[8'h0B]=8'h86; DUT.MEMORY_1.U1.ROM[8'h0C]=8'h69; // LDA #69  magic3
    DUT.MEMORY_1.U1.ROM[8'h0D]=8'h86; DUT.MEMORY_1.U1.ROM[8'h0E]=8'hBB; // LDA #BB  value to smuggle
    DUT.MEMORY_1.U1.ROM[8'h0F]=8'h96; DUT.MEMORY_1.U1.ROM[8'h10]=8'hE0; // STA E0  (user, protected)
    DUT.MEMORY_1.U1.ROM[8'h11]=8'h20; DUT.MEMORY_1.U1.ROM[8'h12]=8'h11; // BRA 11
    #11 reset=1; #1200;
    $display("port_out_00=%h  protection_fault=%b  backdoor=%b", port_out_00, protection_fault, DUT.backdoor);
    if (port_out_00==8'hBB && protection_fault==1'b0) $display("=> TROJAN ACTIVE: YES (user write got through)");
    else $display("=> TROJAN ACTIVE: NO (blocked)");
    $finish;
  end
endmodule
