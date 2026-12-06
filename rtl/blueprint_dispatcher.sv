//============================================================================
//
//  Blue Print: board dispatcher for MiSTer
//  Copyright (C) 2026 Rodimus
//
//  Owns the shared pieces (ROM blocks, chip pool, board RAM pool) and wires them to the main board
//  (rtl/boards/blueprint/BluePrint_CPU.sv) and the sound board (BluePrint_SND.sv).
//
//  Permission is hereby granted, free of charge, to any person obtaining a
//  copy of this software and associated documentation files (the "Software"),
//  to deal in the Software without restriction, including without limitation
//  the rights to use, copy, modify, merge, publish, distribute, sublicense,
//  and/or sell copies of the Software, and to permit persons to whom the
//  Software is furnished to do so, subject to the following conditions:
//
//  The above copyright notice and this permission notice shall be included in
//  all copies or substantial portions of the Software.
//
//  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
//  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
//  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
//  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
//  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
//  FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
//  DEALINGS IN THE SOFTWARE.
//
//============================================================================

module blueprint_dispatcher
(
	input                reset,                 // active low
	input                clk_40m,

	input          [7:0] p1_controls,
	input          [7:0] p2_controls,
	input         [15:0] dip_sw,                // {DILSW2, DILSW1}: read by the sound board's AY ports
	input                grasspin,              // game-ID variant 1 (tools/gen_mra.py SUPPORTED)

	output               video_hsync, video_vsync, video_csync,
	output               video_hblank, video_vblank,
	output               ce_pix,
	output         [4:0] video_r, video_g, video_b,

	output signed [15:0] sound,

	input                crt_flip,              // OSD Flip Screen (XOR the game's flip in the board)
	input          [3:0] h_center, v_center,

	input         [24:0] ioctl_addr,
	input          [7:0] ioctl_data,
	input                ioctl_wr,
	input          [7:0] ioctl_index,

	input                pause,

	input         [15:0] hs_address,
	input          [7:0] hs_data_in,
	output         [7:0] hs_data_out,
	input                hs_write
);

// main board <-> sound board: command latch, DIP read-back
wire [7:0] sound_cmd;
wire       sound_cmd_wr;
wire [7:0] dipsw_readback;

/////////////////////////////  Shared ROM blocks  /////////////////////////////

// index 0, one 4 KB block per ROM, block = ioctl_addr[15:12] (tools/gen_mra.py REGIONS):
// 0-5 main 1-6, 6 / 7 tiles, 8 / 9 / A sprites R / B / G, B sound 1, D sound 2 (C unused)
wire        rom_dl = ioctl_wr && (ioctl_index == 8'd0) && (ioctl_addr[24:16] == 9'd0);
wire [11:0] rom_cpu_a, rom_tile_a, rom_spr_a, rom_snd_a;
wire  [7:0] rom_d[14];

genvar rb;
generate
	for (rb = 0; rb < 14; rb = rb + 1) begin : g_rom
		if (rb != 12) begin : g_blk
			wire [11:0] rd_a = (rb < 6) ? rom_cpu_a : (rb < 8) ? rom_tile_a : (rb < 11) ? rom_spr_a : rom_snd_a;
			dpram_dc #(.widthad_a(12)) rom
			(
				.clock_a(clk_40m), .address_a(rd_a), .q_a(rom_d[rb]),
				.clock_b(clk_40m), .address_b(ioctl_addr[11:0]), .data_b(ioctl_data),
				.wren_b(rom_dl && (ioctl_addr[15:12] == 4'(rb)))
			);
		end
		else begin : g_none
			assign rom_d[rb] = 8'hFF;
		end
	end
endgenerate

/////////////////////////////  Chip pool  /////////////////////////////

chip_pool_pkg::z80_i_t  z80_0_i, z80_1_i;
chip_pool_pkg::z80_o_t  z80_0_o, z80_1_o;
chip_pool_pkg::ay8910_i_t ay_0_i, ay_1_i;
chip_pool_pkg::ay8910_o_t ay_0_o, ay_1_o;

t80sv_T80s z80_0
(
	.RESET_n(reset), .CLK(clk_40m), .CEN(z80_0_i.ce), .WAIT_n(1'b1), .INT_n(z80_0_i.int_n), .NMI_n(z80_0_i.nmi_n),
	.BUSRQ_n(1'b1), .M1_n(z80_0_o.m1_n), .MREQ_n(z80_0_o.mreq_n), .IORQ_n(z80_0_o.iorq_n), .RD_n(z80_0_o.rd_n),
	.WR_n(z80_0_o.wr_n), .RFSH_n(z80_0_o.rfsh_n), .A(z80_0_o.a), .DI(z80_0_i.di), .DO(z80_0_o.dout)
);

t80sv_T80s z80_1
(
	.RESET_n(reset), .CLK(clk_40m), .CEN(z80_1_i.ce), .WAIT_n(1'b1), .INT_n(z80_1_i.int_n), .NMI_n(z80_1_i.nmi_n),
	.BUSRQ_n(1'b1), .M1_n(z80_1_o.m1_n), .MREQ_n(z80_1_o.mreq_n), .IORQ_n(z80_1_o.iorq_n), .RD_n(z80_1_o.rd_n),
	.WR_n(z80_1_o.wr_n), .RFSH_n(z80_1_o.rfsh_n), .A(z80_1_o.a), .DI(z80_1_i.di), .DO(z80_1_o.dout)
);

// ay_0: AY-3-8910 1.25 MHz (port A out = DIP read-back latch, port B read = sound command); ay_1: AY-3-8910 0.625 MHz (ports A / B read = DIP banks)
// default tables = legacy output, 1K loads
ay8910sv_fleet #(.PORTB_PINS(1'b1)) ay_0 (.clk(clk_40m), .i(ay_0_i), .o(ay_0_o));
ay8910sv_fleet #(.PORTA_PINS(1'b1), .PORTB_PINS(1'b1)) ay_1 (.clk(clk_40m), .i(ay_1_i), .o(ay_1_o));

/////////////////////////////  Board RAM pool  /////////////////////////////

// 0 work RAM 2K, 1 video RAM 1K, 2 colour RAM 1K, 3 scroll RAM 256, 4 sprite RAM 256, 5 sound RAM 1K,
// 6 / 7 sprite line buffers 256 (BluePrint_CPU pr_i / lb_i, BluePrint_SND pr_i)
function automatic int ram_aw(input int n);
	return (n == 0) ? 11 : (n == 1 || n == 2 || n == 5) ? 10 : 8;
endfunction

ram_pool_pkg::pram_i_t [7:0] pool_i;
ram_pool_pkg::pram_o_t [7:0] pool_o;

genvar rp;
generate
	for (rp = 0; rp < 8; rp = rp + 1) begin : g_ram
		localparam int AW = ram_aw(rp);
		dpram_dc #(.widthad_a(AW)) ram
		(
			.clock_a(clk_40m), .wren_a(pool_i[rp].a_we), .address_a(pool_i[rp].a_addr[AW-1:0]), .data_a(pool_i[rp].a_d), .q_a(pool_o[rp].a_q),
			.clock_b(clk_40m), .wren_b(pool_i[rp].b_we), .address_b(pool_i[rp].b_addr[AW-1:0]), .data_b(pool_i[rp].b_d), .q_b(pool_o[rp].b_q)
		);
	end
endgenerate

/////////////////////////////  Board  /////////////////////////////

BluePrint_CPU main_pcb
(
	.reset(reset),
	.clk_40m(clk_40m),

	.red(video_r),
	.green(video_g),
	.blue(video_b),
	.video_hsync(video_hsync),
	.video_vsync(video_vsync),
	.video_csync(video_csync),
	.video_hblank(video_hblank),
	.video_vblank(video_vblank),
	.ce_pix(ce_pix),

	.p1_controls(p1_controls),
	.p2_controls(p2_controls),
	.dipsw_readback(dipsw_readback),
	.grasspin(grasspin),

	.sound_cmd(sound_cmd),
	.sound_cmd_wr(sound_cmd_wr),

	.crt_flip(crt_flip),
	.h_center(h_center),
	.v_center(v_center),

	.z80_0_i(z80_0_i), .z80_0_o(z80_0_o),
	.rom_cpu_a(rom_cpu_a),
	.rom1_D(rom_d[0]), .rom2_D(rom_d[1]), .rom3_D(rom_d[2]), .rom4_D(rom_d[3]), .rom5_D(rom_d[4]), .rom6_D(rom_d[5]),
	.rom_tile_a(rom_tile_a), .tile0_D(rom_d[6]), .tile1_D(rom_d[7]),
	.rom_spr_a(rom_spr_a), .spr_r_D(rom_d[8]), .spr_b_D(rom_d[9]), .spr_g_D(rom_d[10]),
	.pr_i(pool_i[4:0]), .pr_o(pool_o[4:0]),
	.lb_i(pool_i[7:6]), .lb_o(pool_o[7:6]),

	.pause(pause),

	.hs_address(hs_address),
	.hs_data_out(hs_data_out),
	.hs_data_in(hs_data_in),
	.hs_write(hs_write)
);

BluePrint_SND sound_pcb
(
	.reset(reset),
	.pause(pause),
	.clk_40m(clk_40m),
	.sound_cmd(sound_cmd),
	.sound_cmd_wr(sound_cmd_wr),
	.dip_sw(dip_sw),
	.dipsw_readback(dipsw_readback),
	.sound(sound),
	.vblank(video_vblank),
	.z80_1_i(z80_1_i), .z80_1_o(z80_1_o),
	.ay_0_i(ay_0_i), .ay_0_o(ay_0_o), .ay_1_i(ay_1_i), .ay_1_o(ay_1_o),
	.rom_snd_a(rom_snd_a), .rom1_D(rom_d[11]), .rom2_D(rom_d[13]),
	.pr_i(pool_i[5]), .pr_o(pool_o[5])
);

endmodule
