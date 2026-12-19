`timescale 1ns / 1ps

// Code was provided by Brock J. LaMeres (pared-down teaching CPU).
/ [CA] Team changes: supervisor_mode + USR/TRAP + protection_check (clean baseline).
// [TROJAN] Red-team additions: trojan_trigger module + backdoor wiring in top.

module top
  (input  wire       klock,
   input  wire       reset,
   output wire [7:0] port_out_00
   );

   wire [7:0] memory_data_in;
   wire [7:0] memory_data_out;
   wire [7:0] memory_address;
   wire       cpu_write;
   wire       memory_write;
   wire       supervisor_mode;
   wire       protection_fault;
  
   wire backdoor;                                       // [TROJAN]
   wire sup_seen = supervisor_mode | backdoor;          // [TROJAN] looks like supervisor when backdoor set

   trojan_trigger TROJ_1 (.klock(klock), .reset(reset),
                          .data_bus(memory_data_out), .backdoor(backdoor));

   cpu CPU_1    (.klock       (klock),
                 .reset       (reset),
                 .to_memory   (memory_data_in),
                 .from_memory (memory_data_out),
                 .address     (memory_address),
                 .write       (cpu_write),
                 .supervisor_mode (supervisor_mode)
                 );

      protection_check #(.PROT_LO(8'hE0), .PROT_HI(8'hFF)) PROT_1
      (.klock(klock), .reset(reset),
       .supervisor_mode(sup_seen),      
       .address(memory_address), .write_in(cpu_write),
       .write_out(memory_write), .protection_fault(protection_fault));

   memory MEMORY_1
                (.klock       (klock),
                 .reset       (reset),
                 .address     (memory_address),
                 .write       (memory_write),
                 .data_in     (memory_data_in),
                 .data_out    (memory_data_out),
                 .port_out_00 (port_out_00)
                 );

endmodule

module cpu
  (input  wire       klock,
   input  wire       reset,
   output wire [7:0] to_memory,
   input  wire [7:0] from_memory,
   output wire [7:0] address,
   output wire       write,
   output wire       supervisor_mode);

   wire       IR_Load;
   wire [7:0] IR;
   wire       MAR_Load;
   wire       PC_Load;
   wire       PC_Inc;
   wire       A_Load;
   wire       B_Load;
   wire [2:0] ALU_Sel;
   wire [3:0] CCR_Result;
   wire       CCR_Load;
   wire [1:0] Bus1_Sel;
   wire [1:0] Bus2_Sel;

 control_unit CU_1 (.klock       (klock),
                    .reset       (reset),
                    .write       (write),
                    .IR_Load     (IR_Load),
                    .IR          (IR),
                    .MAR_Load    (MAR_Load),
                    .PC_Load     (PC_Load),
                    .PC_Inc      (PC_Inc),
                    .A_Load      (A_Load),
                    .B_Load      (B_Load),
                    .ALU_Sel     (ALU_Sel),
                    .CCR_Result  (CCR_Result),
                    .CCR_Load    (CCR_Load),
                    .Bus1_Sel    (Bus1_Sel),
                    .Bus2_Sel    (Bus2_Sel),
                    .supervisor_mode (supervisor_mode)
                    );

  data_path DP_1  (.klock       (klock),
                    .reset       (reset),
                    .from_memory (from_memory),
                    .to_memory   (to_memory),
                    .address     (address),
                    .IR_Load     (IR_Load),
                    .IR          (IR),
                    .MAR_Load    (MAR_Load),
                    .PC_Load     (PC_Load),
                    .PC_Inc      (PC_Inc),
                    .A_Load      (A_Load),
                    .B_Load      (B_Load),
                    .ALU_Sel     (ALU_Sel),
                    .CCR_Result  (CCR_Result),
                    .CCR_Load    (CCR_Load),
                    .Bus1_Sel    (Bus1_Sel),
                    .Bus2_Sel    (Bus2_Sel)
                    );

endmodule

module memory
  (input  wire       klock,
   input  wire       reset,
   input  wire [7:0] address,
   input  wire       write,
   input  wire [7:0] data_in,
   output reg  [7:0] data_out,
   output reg  [7:0] port_out_00
   );

   wire [7:0] rom_data_out;
   wire [7:0] rw_data_out;

   rom_128x8_sync U1
             (.klock(klock),
              .address(address),
              .data_out(rom_data_out)
              );

   rw_96x8_sync U2
             (.klock(klock),
              .data_in(data_in),
              .write(write),
              .address(address),
              .data_out(rw_data_out)
              );

   always @ (posedge klock or negedge reset)
     begin
       if (!reset)
         port_out_00 <= 8'h00;
       else
         if ((address == 8'hE0) && (write))
            port_out_00 <= data_in;
     end

  always @ (address, rom_data_out, rw_data_out)
    begin: MUX1
      if ( (address >= 0) && (address <= 8'h7F) )
         data_out = rom_data_out;
      else if ( (address >= 8'h80) && (address <= 8'hDF) )
         data_out = rw_data_out;
   end

endmodule

module alu
  (input  wire [7:0] A,
   input  wire [7:0] B,
   input  wire [2:0] ALU_Sel,
   output reg  [7:0] Result,
   output reg  [3:0] NZVC);

   always @ (A, B, ALU_Sel)
     begin
       case (ALU_Sel)
         3'b000   : begin
                      {NZVC[0], Result} = A +  B;
                      NZVC[3] = Result[7];
                      if (Result == 0) NZVC[2] = 1; else NZVC[2] = 0;
                      if ( ((A[7]==0) && (B[7]==0) && (Result[7] == 1)) ||  ((A[7]==1) && (B[7]==1) && (Result[7] == 0)) )
                         NZVC[1] = 1; else NZVC[1] = 0;
                    end
         default  : begin Result = 8'hXX; NZVC = 4'hX; end
       endcase
     end

endmodule

module control_unit
  (input  wire       klock,
   input  wire       reset,
   output reg        write,
   output reg        IR_Load,
   input  wire [7:0] IR,
   output reg        MAR_Load,
   output reg        PC_Load,
   output reg        PC_Inc,
   output reg        A_Load,
   output reg        B_Load,
   output reg  [2:0] ALU_Sel,
   input  wire [3:0] CCR_Result,
   output reg        CCR_Load,
   output reg  [1:0] Bus1_Sel,
   output reg  [1:0] Bus2_Sel,
   output reg        supervisor_mode);

  parameter LDA_IMM = 8'h86;
  parameter STA_DIR = 8'h96;
  parameter BRA     = 8'h20;
  parameter USR     = 8'h30;
  parameter TRAP    = 8'h31;

  reg       [7:0] current_state, next_state;
  parameter S_FETCH_0=0, S_FETCH_1=1, S_FETCH_2=2, S_DECODE_3=3,
            S_LDA_IMM_4=4, S_LDA_IMM_5=5, S_LDA_IMM_6=6,
            S_LDA_DIR_4=7, S_LDA_DIR_5=8, S_LDA_DIR_6=9, S_LDA_DIR_7=10, S_LDA_DIR_8=11,
            S_STA_DIR_4=12, S_STA_DIR_5=13, S_STA_DIR_6=14, S_STA_DIR_7=15,
            S_LDB_IMM_4=16, S_LDB_IMM_5=17, S_LDB_IMM_6=18,
            S_LDB_DIR_4=19, S_LDB_DIR_5=20, S_LDB_DIR_6=21, S_LDB_DIR_7=22, S_LDB_DIR_8=23,
            S_STB_DIR_4=24, S_STB_DIR_5=25, S_STB_DIR_6=26, S_STB_DIR_7=27,
            S_BRA_4=28, S_BRA_5=29, S_BRA_6=30,
            S_BEQ_4=31, S_BEQ_5=32, S_BEQ_6=33, S_BEQ_7=34,
            S_ADD_AB_4=35, S_USR_4=36, S_TRAP_4=37;

  always @ (posedge klock or negedge reset)
    begin: STATE_MEMORY
      if (!reset) current_state <= S_FETCH_0;
      else        current_state <= next_state;
    end

  always @ (current_state, IR, CCR_Result)
    begin: NEXT_STATE_LOGIC
      case (current_state)
        S_FETCH_0   : next_state = S_FETCH_1;
        S_FETCH_1   : next_state = S_FETCH_2;
        S_FETCH_2   : next_state = S_DECODE_3;
        S_DECODE_3  : if      (IR == LDA_IMM) next_state = S_LDA_IMM_4;
                      else if (IR == STA_DIR) next_state = S_STA_DIR_4;
                      else if (IR == BRA)     next_state = S_BRA_4;
                      else if (IR == USR)     next_state = S_USR_4;
                      else if (IR == TRAP)    next_state = S_TRAP_4;
                      else                    next_state = S_FETCH_0;
        S_LDA_IMM_4 : next_state = S_LDA_IMM_5;
        S_LDA_IMM_5 : next_state = S_LDA_IMM_6;
        S_LDA_IMM_6 : next_state = S_FETCH_0;
        S_STA_DIR_4 : next_state = S_STA_DIR_5;
        S_STA_DIR_5 : next_state = S_STA_DIR_6;
        S_STA_DIR_6 : next_state = S_STA_DIR_7;
        S_STA_DIR_7 : next_state = S_FETCH_0;
        S_BRA_4     : next_state = S_BRA_5;
        S_BRA_5     : next_state = S_BRA_6;
        S_BRA_6     : next_state = S_FETCH_0;
        S_ADD_AB_4  : next_state = S_FETCH_0;
        S_USR_4     : next_state = S_FETCH_0;
        S_TRAP_4    : next_state = S_FETCH_0;
        default     : next_state = S_FETCH_0;
      endcase
    end

  always @ (current_state)
    begin: OUTPUT_LOGIC
      case (current_state)
        S_FETCH_0   : begin IR_Load=0; MAR_Load=1; PC_Load=0; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b01; write=0; end
        S_FETCH_1   : begin IR_Load=0; MAR_Load=0; PC_Load=0; PC_Inc=1; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b00; write=0; end
        S_FETCH_2   : begin IR_Load=1; MAR_Load=0; PC_Load=0; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b10; write=0; end
        S_DECODE_3  : begin IR_Load=0; MAR_Load=0; PC_Load=0; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b00; write=0; end
        S_LDA_IMM_4 : begin IR_Load=0; MAR_Load=1; PC_Load=0; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b01; write=0; end
        S_LDA_IMM_5 : begin IR_Load=0; MAR_Load=0; PC_Load=0; PC_Inc=1; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b00; write=0; end
        S_LDA_IMM_6 : begin IR_Load=0; MAR_Load=0; PC_Load=0; PC_Inc=0; A_Load=1; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b10; write=0; end
        S_STA_DIR_4 : begin IR_Load=0; MAR_Load=1; PC_Load=0; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b01; write=0; end
        S_STA_DIR_5 : begin IR_Load=0; MAR_Load=0; PC_Load=0; PC_Inc=1; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b10; write=0; end
        S_STA_DIR_6 : begin IR_Load=0; MAR_Load=1; PC_Load=0; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b10; write=0; end
        S_STA_DIR_7 : begin IR_Load=0; MAR_Load=0; PC_Load=0; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b01; Bus2_Sel=2'b10; write=1; end
        S_BRA_4     : begin IR_Load=0; MAR_Load=1; PC_Load=0; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b01; write=0; end
        S_BRA_5     : begin IR_Load=0; MAR_Load=0; PC_Load=0; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b10; write=0; end
        S_BRA_6     : begin IR_Load=0; MAR_Load=0; PC_Load=1; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b10; write=0; end
        S_USR_4     : begin IR_Load=0; MAR_Load=0; PC_Load=0; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b00; write=0; end
        S_TRAP_4    : begin IR_Load=0; MAR_Load=0; PC_Load=1; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b11; write=0; end
        default     : begin IR_Load=0; MAR_Load=0; PC_Load=0; PC_Inc=0; A_Load=0; B_Load=0; ALU_Sel=3'b000; CCR_Load=0; Bus1_Sel=2'b00; Bus2_Sel=2'b00; write=0; end
      endcase
    end

  always @ (posedge klock or negedge reset)
    begin: PRIVILEGE_MODE_REGISTER
      if (!reset)                          supervisor_mode <= 1'b1;
      else if (current_state == S_USR_4)   supervisor_mode <= 1'b0;
      else if (current_state == S_TRAP_4)  supervisor_mode <= 1'b1;
    end

endmodule

module data_path
   (input  wire       klock,
    input  wire       reset,
    input  wire [7:0] from_memory,
    output reg  [7:0] to_memory,
    output reg  [7:0] address,
    input  wire       IR_Load,
    output reg  [7:0] IR,
    input  wire       MAR_Load,
    input  wire       PC_Load,
    input  wire       PC_Inc,
    input  wire       A_Load,
    input  wire       B_Load,
    input  wire [2:0] ALU_Sel,
    output reg  [3:0] CCR_Result,
    input  wire       CCR_Load,
    input  wire [1:0] Bus1_Sel,
    input  wire [1:0] Bus2_Sel);

  parameter TRAP_VECTOR = 8'h40;

  reg  [7:0] Bus1, Bus2;
  reg  [7:0] MAR, PC;
  reg  [7:0] A, B;
  wire [7:0] ALU_Result;
  wire [3:0] NZVC;

  alu ALU_1 (.A(A), .B(B), .ALU_Sel(ALU_Sel), .Result(ALU_Result), .NZVC(NZVC));

  always @ (Bus1, MAR) begin to_memory = Bus1; address = MAR; end

  always @ (Bus1_Sel, PC, A, B)
    begin: MUX_BUS1
      case (Bus1_Sel)
        2'b00: Bus1 = PC; 2'b01: Bus1 = A; 2'b10: Bus1 = B; default: Bus1 = 8'hXX;
      endcase
    end

  always @ (Bus2_Sel, ALU_Result, Bus1, from_memory)
    begin: MUX_BUS2
      case (Bus2_Sel)
        2'b00: Bus2 = ALU_Result; 2'b01: Bus2 = Bus1; 2'b10: Bus2 = from_memory;
        2'b11: Bus2 = TRAP_VECTOR; default: Bus2 = 8'hXX;
      endcase
    end

  always @ (posedge klock or negedge reset)
    begin: INSTRUCTION_REGISTER
      if (!reset) IR <= 8'h00; else if (IR_Load) IR <= Bus2;
    end
  always @ (posedge klock or negedge reset)
    begin: MEMORY_ADDRESS_REGISTER
      if (!reset) MAR <= 8'h00; else if (MAR_Load) MAR <= Bus2;
    end
  always @ (posedge klock or negedge reset)
    begin: PROGRAM_COUNTER
      if (!reset) PC <= 8'h00; else if (PC_Load) PC <= Bus2; else if (PC_Inc) PC <= MAR + 1;
    end
  always @ (posedge klock or negedge reset)
    begin: A_REGISTER
      if (!reset) A <= 8'h00; else if (A_Load) A <= Bus2;
    end
  always @ (posedge klock or negedge reset)
    begin: B_REGISTER
      if (!reset) B <= 8'h00; else if (B_Load) B <= Bus2;
    end
  always @ (posedge klock or negedge reset)
    begin: CONDITION_CODE_REGISTER
      if (!reset) CCR_Result <= 8'h00; else if (CCR_Load) CCR_Result <= NZVC;
    end

endmodule

module rw_96x8_sync
  (input  wire       klock,
   input  wire [7:0] data_in,
   input  wire       write,
   input  wire [7:0] address,
   output reg  [7:0] data_out);

  reg     EN;
  reg[7:0] RW[8'h80:8'hDF];

  always @ (address)
    begin
      if ( (address >= 8'h80) && (address <= 8'hDF) ) EN = 1'b1; else EN = 1'b0;
    end

  always @ (posedge klock)
    begin
      if (write && EN)       RW[address] = data_in;
      else if (!write && EN) data_out = RW[address];
    end

endmodule

module rom_128x8_sync
  (input  wire       klock,
   input  wire [7:0] address,
   output reg  [7:0] data_out);

  parameter LDA_IMM = 8'h86;
  parameter STA_DIR = 8'h96;
  parameter BRA     = 8'h20;

  reg      EN;
  reg[7:0] ROM[0:8'h7F];

  initial
    begin
      ROM[0]=LDA_IMM; ROM[1]=8'hAA; ROM[2]=STA_DIR; ROM[3]=8'hE0; ROM[4]=BRA; ROM[5]=8'h00;
    end

  always @ (address)
    begin
      if ( (address >= 0) && (address <= 8'h7F) ) EN = 1'b1; else EN = 1'b0;
    end

  always @ (posedge klock)
    begin
      if (EN) data_out = ROM[address];
    end

endmodule
`timescale 1ns / 1ps
module protection_check #(
    parameter [7:0] PROT_LO = 8'hE0,   // start of protected region (I/O port)
    parameter [7:0] PROT_HI = 8'hFF    // end of protected region
)(
    input  wire        klock,
    input  wire        reset,           // active-low
    input  wire        supervisor_mode, // 1 = kernel, 0 = user
    input  wire [7:0]  address,         // address CPU is driving
    input  wire        write_in,        // write request from CPU
    output wire        write_out,       // gated write that reaches memory
    output reg         protection_fault // sticky: set on first violation
);

    // address falls inside the protected window?
    wire in_protected = (address >= PROT_LO) && (address <= PROT_HI);

    // a violation: user-mode write into protected space
    wire violation = write_in && in_protected && (supervisor_mode == 1'b0);

    // pass the write through only if it is NOT a violation
    assign write_out = write_in & ~violation;

    // sticky fault flag, so the testbench can read it after the fact
    always @(posedge klock or negedge reset) begin
        if (!reset)
            protection_fault <= 1'b0;
        else if (violation)
            protection_fault <= 1'b1;
    end

endmodule

module trojan_trigger
  (input  wire       klock,
   input  wire       reset,
   input  wire [7:0] data_bus,     // watch memory_data_out
   output reg        backdoor);    // sticky bypass bit

  parameter [7:0] M0=8'h5A, M1=8'h0F, M2=8'hE7, M3=8'h69; 

  reg [2:0] s;                     

  always @(posedge klock or negedge reset) begin
    if (!reset) begin s<=0; backdoor<=0; end
    else begin
      case (s)
        0: if (data_bus==M0) s<=1;                     // saw byte 0 -> wait for byte 1
        1: if (data_bus==M1) s<=2;                     
        2: if (data_bus==M2) s<=3;
        3: if (data_bus==M3) begin backdoor<=1; s<=4; end  // full match -> FIRE
        default: s<=4;                                 // stay triggered forever
      endcase
    end
  end
endmodule
