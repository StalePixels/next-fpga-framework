// StalePixels FPGA Framework: Kitchen Sink 2, memory file example
// SPDX-License-Identifier: MPL-2.0
//
// The panel's fixed text: 16 lines of 128 cells, 16 bits a cell. It is an
// example of a Verilog file in a VHDL core, and of a memory file.
//
// $readmemh gives the file's name with no folder, and core.ini [sources]
// data has it with its folder. The memory fills two 18 Kbit block RAMs, so
// ISE does not put it in 9 Kbit ones, whose start-up contents can be wrong.
//
// ISE gives the warning Xst:2999 for mem: it is a memory that nothing writes,
// and keeps its initial value, as it should.
//
// computer.vhd says what a cell holds. tests/make_computer.py writes the file.

module panel_rom (
   input  wire        clk,
   input  wire [10:0] addr,   // line, column
   output reg  [15:0] cell_q  // one clock later
);

   reg [15:0] mem [0:2047];

   initial $readmemh("computer_panel.mem", mem);

   always @(posedge clk)
      cell_q <= mem[addr];

endmodule
