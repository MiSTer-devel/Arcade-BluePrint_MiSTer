//============================================================================
//  blueprint_dispatcher - Blue Print shared pools and boards
//  Copyright (C) 2026 Rodimus
//
//  One board pair: the main board (rtl/boards/blueprint/BluePrint_CPU.sv) and the sound board (BluePrint_SND.sv).
//  Their CPUs, AY-3-8910s, ROM store and RAMs live here once; the boards drive the pool ports (Pool contract in the
//  core's Claude/ note).
//============================================================================

module blueprint_dispatcher
(
	input  logic        reset,
	input  logic        clk_40m,
	input  logic        pause,

	input  logic  [7:0] p1_controls,
	input  logic  [7:0] p2_controls,
	input  logic [15:0] dip_sw,             // {DILSW2, DILSW1}

	input  logic        crt_flip,
	input  logic  [3:0] h_center,
	input  logic  [3:0] v_center,

	output logic        video_hsync,
	output logic        video_vsync,
	output logic        video_csync,
	output logic        video_hblank,
	output logic        video_vblank,
	output logic        ce_pix,
	output logic  [4:0] video_r,
	output logic  [4:0] video_g,
	output logic  [4:0] video_b,

	output logic signed [15:0] sound,

	input  logic [24:0] ioctl_addr,
	input  logic  [7:0] ioctl_data,
	input  logic        ioctl_wr,
	input  logic  [7:0] ioctl_index,

	input  logic [15:0] hs_address,
	input  logic  [7:0] hs_data_in,
	output logic  [7:0] hs_data_out,
	input  logic        hs_write
);

/////////////////////////////  Shared ROM blocks  /////////////////////////////

// index 0, one 4 KB block per ROM, block = ioctl_addr[15:12] (tools/gen_mra.py REGIONS):
// 0-5 main 1-6, 6 / 7 tiles, 8 / 9 / A sprites R / B / G, B sound 1, D sound 2
logic       rom_dl;
logic [3:0] rom_blk;
assign rom_dl  = ioctl_wr && (ioctl_index == 8'd0) && (ioctl_addr[24:16] == 9'd0);
assign rom_blk = ioctl_addr[15:12];

logic [11:0] rom_cpu_a, rom_tile_a, rom_spr_a, rom_snd_a;
logic  [7:0] rom_d[14];                 // rom_d[block]; block C (0xC000) is not used

function automatic logic [11:0] rom_rd_addr(input int blk, input logic [11:0] cpu, tile, spr, snd);
	rom_rd_addr = (blk < 6) ? cpu : (blk < 8) ? tile : (blk < 11) ? spr : snd;
endfunction

genvar rb;
generate
	for (rb = 0; rb < 14; rb = rb + 1) begin : rom
		if (rb != 12) begin : blk
			dpram_dc #(.widthad_a(12)) store
			(
				.clock_a(clk_40m), .address_a(rom_rd_addr(rb, rom_cpu_a, rom_tile_a, rom_spr_a, rom_snd_a)), .q_a(rom_d[rb]),
				.clock_b(clk_40m), .address_b(ioctl_addr[11:0]), .data_b(ioctl_data), .wren_b(rom_dl && rom_blk == 4'(rb))
			);
		end
		else begin : none
			assign rom_d[rb] = 8'h00;
		end
	end
endgenerate

/////////////////////////////  Shared CPU / sound chip pool  /////////////////////////////

chip_pool_pkg::z80_i_t    z80_0_i, z80_1_i;     // z80_0 main, z80_1 sound
chip_pool_pkg::z80_o_t    z80_0_o, z80_1_o;
chip_pool_pkg::ay8910_i_t ay_0_i, ay_1_i;       // ay_0 1.25 MHz, ay_1 0.625 MHz (sound board)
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

// ay_0: port A out = DIP read-back latch, port B in = sound command; ay_1: ports A / B in = DIP banks
ay8910sv_fleet #(.PORTB_PINS(1'b1))                    ay_0 (.clk(clk_40m), .i(ay_0_i), .o(ay_0_o));
ay8910sv_fleet #(.PORTA_PINS(1'b1), .PORTB_PINS(1'b1)) ay_1 (.clk(clk_40m), .i(ay_1_i), .o(ay_1_o));

/////////////////////////////  Shared RAM pool  /////////////////////////////

//   block 0 (2K)  work RAM, port B = hiscore      block 4 (256)  sprite RAM
//   block 1 (1K)  video RAM                       block 5 (1K)   sound RAM
//   block 2 (1K)  colour RAM                      block 6 / 7 (256)  sprite line buffers 0 / 1
//   block 3 (256) scroll RAM
localparam int RAM_BLOCKS = 8;

ram_pool_pkg::pram_i_t [RAM_BLOCKS-1:0] pool_i;
ram_pool_pkg::pram_o_t [RAM_BLOCKS-1:0] pool_o;

function automatic int ram_aw(input int n);
	case (n)
		0:       ram_aw = 11;
		1, 2, 5: ram_aw = 10;
		default: ram_aw = 8;
	endcase
endfunction

genvar pn;
generate
	for (pn = 0; pn < RAM_BLOCKS; pn = pn + 1) begin : rpool
		localparam int AW = ram_aw(pn);
		dpram_dc #(.widthad_a(AW)) ram
		(
			.clock_a(clk_40m), .address_a(pool_i[pn].a_addr[AW-1:0]), .data_a(pool_i[pn].a_d), .wren_a(pool_i[pn].a_we),
			.q_a(pool_o[pn].a_q),
			.clock_b(clk_40m), .address_b(pool_i[pn].b_addr[AW-1:0]), .data_b(pool_i[pn].b_d), .wren_b(pool_i[pn].b_we),
			.q_b(pool_o[pn].b_q)
		);
	end
endgenerate

/////////////////////////////  Boards  /////////////////////////////

logic [7:0] snd_cmd;                    // main -> sound latch
logic       snd_cmd_wr;
logic [7:0] dip_readback;               // sound board's DIP read-back latch -> main board

BluePrint_CPU main_board
(
	.reset(reset), .clk_40m(clk_40m), .pause(pause),
	.red(video_r), .green(video_g), .blue(video_b),
	.video_hsync(video_hsync), .video_vsync(video_vsync), .video_csync(video_csync),
	.video_hblank(video_hblank), .video_vblank(video_vblank), .ce_pix(ce_pix),
	.p1_controls(p1_controls), .p2_controls(p2_controls), .dipsw_readback(dip_readback),
	.sound_cmd(snd_cmd), .sound_cmd_wr(snd_cmd_wr),
	.crt_flip(crt_flip), .h_center(h_center), .v_center(v_center),
	.z80_0_i(z80_0_i), .z80_0_o(z80_0_o),
	.rom_cpu_a(rom_cpu_a),
	.rom1_D(rom_d[0]), .rom2_D(rom_d[1]), .rom3_D(rom_d[2]), .rom4_D(rom_d[3]), .rom5_D(rom_d[4]), .rom6_D(rom_d[5]),
	.rom_tile_a(rom_tile_a), .tile0_D(rom_d[6]), .tile1_D(rom_d[7]),
	.rom_spr_a(rom_spr_a), .spr_r_D(rom_d[8]), .spr_b_D(rom_d[9]), .spr_g_D(rom_d[10]),
	.pr_i(pool_i[4:0]), .pr_o(pool_o[4:0]),
	.lb_i(pool_i[7:6]), .lb_o(pool_o[7:6]),
	.hs_address(hs_address), .hs_data_out(hs_data_out), .hs_data_in(hs_data_in), .hs_write(hs_write)
);

BluePrint_SND sound_board
(
	.reset(reset), .clk_40m(clk_40m), .pause(pause),
	.sound_cmd(snd_cmd), .sound_cmd_wr(snd_cmd_wr),
	.dip_sw(dip_sw), .dipsw_readback(dip_readback),
	.vblank(video_vblank),
	.sound(sound),
	.z80_1_i(z80_1_i), .z80_1_o(z80_1_o),
	.ay_0_i(ay_0_i), .ay_0_o(ay_0_o), .ay_1_i(ay_1_i), .ay_1_o(ay_1_o),
	.rom_snd_a(rom_snd_a), .rom1_D(rom_d[11]), .rom2_D(rom_d[13]),
	.pr_i(pool_i[5]), .pr_o(pool_o[5])
);

endmodule
