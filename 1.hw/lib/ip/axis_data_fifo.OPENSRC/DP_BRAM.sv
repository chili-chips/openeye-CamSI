module DP_BRAM #(
  parameter int W = 256,
  parameter int D = 64
)(
//Side-A
  input   logic                 clka,

  input   logic                 ena,
  input   logic[$clog2(D)-1:0]  addra,
  input   logic[(W/8)-1:0]      wea,
  input   logic[W-1:0]          dina,
  output  logic[W-1:0]          douta,

//Side-B
  input   logic                 clkb,

  input   logic                 enb,
  input   logic[$clog2(D)-1:0]  addrb,
  input   logic[(W/8)-1:0]      web,
  input   logic[W-1:0]          dinb,
  output  logic[W-1:0]          doutb
);

//---Storage
logic[W-1:0] mem[D];

// One plain always per port, not always_ff: IEEE 1800 lets only one always_ff
// write a variable, and a true dual-port RAM writes it from both ports. Two
// plain always blocks are the legal form, and the one of the Vivado and Yosys
// true dual-port templates (byte write enables, read-first), so the tools
// still infer a block RAM. Do not turn them back into always_ff.

//---Port A
always @(posedge clka) begin
   if (ena == 1'b1) begin
      for (int i = 0; i < (W/8); i++) begin
         if (wea[i] == 1'b1) begin
            mem[addra][8*i +: 8] <= dina[8*i +: 8];
         end
      end
      douta <= mem[addra];
   end
end

//---Port B
always @(posedge clkb) begin
   if (enb == 1'b1) begin
      for (int i = 0; i < (W/8); i++) begin
         if (web[i] == 1'b1) begin
            mem[addrb][8*i +: 8] <= dinb[8*i +: 8];
         end
      end
      doutb <= mem[addrb];
   end
end

endmodule: DP_BRAM
