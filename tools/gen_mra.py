#!/usr/bin/env python3
"""Generate MRAs for the BluePrint core straight from MAME source. Engine: RodimusCoresMaster_MiSTer/tools/mra_lib.py
(its docstring has the release layout, the ioctl index map and the game-ID block).

Usage:
    gen_mra.py <releases_dir> [set ...]      (no sets: every supported set)
    gen_mra.py --check                       every GAME() in DRIVERS accounted for, every ROM_START parsed
"""
import sys
sys.path.insert(0, "/Work/Projects/RodimusCoresMaster_MiSTer/tools")
import mra_lib


class Core(mra_lib.Core):
    RBF = "BluePrint"
    DRIVERS = ["blueprnt.cpp"]
    MACRO_HEADERS = []
    CLK_HZ, FRAME_HZ = 40_000_000, 5_000_000 / (320 * 264)    # CLK_40M (hiscore clock); 5 MHz pixel, 320 x 264
    ART_NATIVE = (256, 224)                                    # MAME visible area 256 x 224 (lines 16-239)
    REGIONS = {                                                # index 0 layout (blueprint_dispatcher.sv)
        "maincpu":  (0x00000, 0x6000),                         # main_rom1-6, 6 x 4 KB
        "gfx1":     (0x06000, 0x2000),                         # tile_rom0 / 1
        "gfx2":     (0x08000, 0x3000),                         # spr_rom_r / b / g
        "audiocpu": (0x0B000, 0x3000),                         # snd_rom1 0x0B000, snd_rom2 0x0D000 (MAME 0x0000 / 0x2000)
    }
    SUPPORTED = {("blueprnt", "empty_init"): 0, ("grasspin", "empty_init"): 1}
    SKIP = {"unkzilec": "MACHINE_NOT_WORKING: only the graphics ROMs are dumped"}
    HISCORE_INIT_FRAME = {"blueprnt": 17, "saturnzi": 44, "grasspin": 5}   # MAME write tap: last boot-time table write
    HISCORE_OWN = {"grasspin": ["@:maincpu,program,8700,50,50,fd"]}     # not in hiscore.dat: the owner's own MAME find
    FOUR_PLAYERS = False
    PORTS = [("P1",), ("P2",), ("DILSW1",), ("DILSW2",), ("UNUSED4",), ("UNUSED5",)]   # 6 slots = top level NP 6

    def __init__(self):
        super().__init__()
        for name, lines in self.HISCORE_OWN.items():
            self.hiscores.setdefault(name, lines)

    def hiscore_addr(self, g, a):
        """main RAM 0x8000-0x87FF = the core's hiscore port 0x0000-0x07FF"""
        return a - 0x8000


if __name__ == "__main__":
    Core().main(sys.argv)
