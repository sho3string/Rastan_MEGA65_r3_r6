// Verilator testbench for jtrastan_m65 (MEGA65 wrapper of Jotego's Rastan core)
//
// Serves the ROM buses from the MEGA65 ROM files built by build_rastan_roms.py:
//   main/snd/pcm0/pcm1: model of hr_rom_cache.vhd (8 lines x 16 bytes per client,
//                       miss latency 25..90 cycles, one fill at a time)
//   scr0/scr1/orom:     BRAM model (one cycle latency, tag compare)
// Writes frames as PPM files.
#include "Vjtrastan_m65.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <vector>
#include <string>

static std::vector<uint8_t> load(const char* dir, const char* name) {
    std::string p = std::string(dir) + "/" + name;
    FILE* f = fopen(p.c_str(), "rb");
    if (!f) { fprintf(stderr, "cannot open %s\n", p.c_str()); exit(1); }
    std::vector<uint8_t> d;
    int c;
    while ((c = fgetc(f)) != EOF) d.push_back((uint8_t)c);
    fclose(f);
    return d;
}

struct HrClient {
    const std::vector<uint8_t>* rom;
    bool wide;
    uint32_t tag[8];
    bool valid[8];
    uint8_t data[8][16];
};

static uint8_t rd(const std::vector<uint8_t>& r, uint32_t a) { return a < r.size() ? r[a] : 0xff; }

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    const char* romdir = argc > 1 ? argv[1] : "roms";
    int frames = argc > 2 ? atoi(argv[2]) : 10;
    int dump_every = argc > 3 ? atoi(argv[3]) : 1;
    int coin_frame = argc > 4 ? atoi(argv[4]) : -1;

    auto mainr = load(romdir, "rastan_main.rom");
    auto sndr  = load(romdir, "rastan_snd.rom");
    auto pcmr  = load(romdir, "rastan_pcm.rom");
    auto scrr  = load(romdir, "rastan_scr.rom");
    auto objr  = load(romdir, "rastan_obj.rom");

    Vjtrastan_m65* top = new Vjtrastan_m65;
    HrClient cl[4] = {{&mainr, true}, {&sndr, false}, {&pcmr, false}, {&pcmr, false}};
    for (auto& c : cl) for (int i = 0; i < 8; i++) c.valid[i] = false;

    int fill_client = -1, fill_line = 0, fill_cnt = 0, rr = 0;
    uint32_t fill_laddr = 0;
    uint64_t misses = 0;

    // BRAM models: registered address
    uint32_t scr0_tag = ~0u, scr1_tag = ~0u, obj_tag = ~0u;

    top->rst = 1;
    top->clk = 0;
    top->cab_1p = 3; top->coin = 3; top->joystick1 = 0x3f; top->joystick2 = 0x3f;
    top->service = 1; top->tilt = 1; top->dip_test = 1; top->dip_pause = 1;
    top->dipsw = 0xfffe;   // DSWB=ff, DSWA=fe (upright, defaults)
    top->gun_x = 0; top->gun_y = 0;

    const int W = 512, H = 300;
    std::vector<uint32_t> fb(W * H, 0);
    int x = 0, y = 0, frame = 0;
    int last_vs = 0, last_hs = 0, last_lvbl = 1;
    int visw = 0, vish = 0, curw = 0;
    uint64_t cyc = 0;
    long rnd = 12345;
    auto rnd_next = [&]() { rnd = rnd * 1103515245 + 12345; return (rnd >> 16) & 0x7fff; };

    auto eval_comb = [&]() {
        // HyperRAM cache model outputs (combinational, like hr_rom_cache.vhd)
        uint32_t addr[4] = { (uint32_t)top->main_addr << 1, top->snd_addr, top->pcm0_addr, top->pcm1_addr };
        int cs[4] = { top->main_cs, top->snd_cs, top->pcm0_cs, top->pcm1_cs };
        int ok[4]; uint16_t dout[4];
        for (int i = 0; i < 4; i++) {
            uint32_t a = addr[i];
            int line = (a >> 4) & 7;
            bool hit = cl[i].valid[line] && cl[i].tag[line] == (a >> 7);
            ok[i] = cs[i] && hit;
            if (cl[i].wide) dout[i] = cl[i].data[line][(a & 14) | 1] << 8 | cl[i].data[line][a & 14];
            else dout[i] = cl[i].data[line][a & 15];
        }
        top->main_data = dout[0]; top->main_ok = ok[0];
        top->snd_data  = dout[1] & 0xff; top->snd_ok = ok[1];
        top->pcm0_data = dout[2] & 0xff; top->pcm0_ok = ok[2];
        top->pcm1_data = dout[3] & 0xff; top->pcm1_ok = ok[3];
        // BRAM models
        auto w32 = [&](const std::vector<uint8_t>& r, uint32_t la) {
            uint32_t b = la * 4;
            return (uint32_t)rd(r, b) | (uint32_t)rd(r, b + 1) << 8 | (uint32_t)rd(r, b + 2) << 16 | (uint32_t)rd(r, b + 3) << 24;
        };
        uint32_t s0 = top->scr0rom_addr & 0x1ffff, s1 = top->scr1rom_addr & 0x1ffff, o = top->orom_addr & 0x1ffff;
        top->scr0rom_ok = top->scr0rom_cs && scr0_tag == s0;
        top->scr1rom_ok = top->scr1rom_cs && scr1_tag == s1;
        top->orom_ok    = top->orom_cs && obj_tag == o;
        top->scr0rom_data = w32(scrr, scr0_tag);
        top->scr1rom_data = w32(scrr, scr1_tag);
        top->orom_data    = w32(objr, obj_tag);
    };

    while (frame < frames && !Verilated::gotFinish()) {
        if (cyc == 200) top->rst = 0;
        if (coin_frame >= 0) {
            top->coin   = (frame >= coin_frame && frame < coin_frame + 3) ? 2 : 3;
            top->cab_1p = (frame >= coin_frame + 30 && frame < coin_frame + 33) ? 2 : 3;
        }
        // falling edge
        top->clk = 0; eval_comb(); top->eval(); eval_comb(); top->eval();
        // sample registered-model inputs before the rising edge
        uint32_t s0 = top->scr0rom_addr & 0x1ffff, s1 = top->scr1rom_addr & 0x1ffff, o = top->orom_addr & 0x1ffff;
        // cache fill engine (registered)
        if (fill_client < 0) {
            uint32_t addr[4] = { (uint32_t)top->main_addr << 1, top->snd_addr, top->pcm0_addr, top->pcm1_addr };
            int cs[4] = { top->main_cs, top->snd_cs, top->pcm0_cs, top->pcm1_cs };
            for (int k = 1; k <= 4; k++) {
                int i = (rr + k) % 4;
                uint32_t a = addr[i];
                int line = (a >> 4) & 7;
                bool hit = cl[i].valid[line] && cl[i].tag[line] == (a >> 7);
                if (cs[i] && !hit) {
                    fill_client = i; fill_line = line; fill_laddr = a & ~15u; rr = i;
                    cl[i].valid[line] = false;
                    fill_cnt = 25 + rnd_next() % 66;
                    misses++;
                    break;
                }
            }
        } else if (--fill_cnt == 0) {
            HrClient& c = cl[fill_client];
            for (int b = 0; b < 16; b++) c.data[fill_line][b] = rd(*c.rom, fill_laddr + b);
            c.tag[fill_line] = fill_laddr >> 7;
            c.valid[fill_line] = true;
            fill_client = -1;
        }
        // rising edge
        top->clk = 1; eval_comb(); top->eval();
        scr0_tag = s0; scr1_tag = s1; obj_tag = o;
        eval_comb(); top->eval();
        cyc++;
        if ((cyc & 0x1fffff) == 0) fprintf(stderr, "cyc %llu main_addr %05x cs %d ok %d LVBL %d HS %d misses %llu\n", (unsigned long long)cyc, (unsigned)top->main_addr<<1, top->main_cs, top->main_ok, top->LVBL, top->HS, (unsigned long long)misses);

        // video capture on the pixel clock enable
        if (top->pxl_cen) {
            int lhbl = top->LHBL, lvbl = top->LVBL;
            if (lhbl && lvbl) {
                if (x < W && y < H) {
                    uint32_t r = top->red, g = top->green, b = top->blue;
                    fb[y * W + x] = (r << 3 | r >> 2) << 16 | (g << 3 | g >> 2) << 8 | (b << 3 | b >> 2);
                }
                x++;
            }
            if (top->HS && !last_hs) {
                if (x > 0) { curw = x; y++; }
                x = 0;
            }
            if (!lvbl && last_lvbl) {
                vish = y; visw = curw;
                if (frame % dump_every == 0 || frame == frames - 1) {
                    char name[64];
                    snprintf(name, sizeof name, "frame_%04d.ppm", frame);
                    FILE* f = fopen(name, "wb");
                    fprintf(f, "P6\n%d %d\n255\n", visw, vish);
                    for (int yy = 0; yy < vish; yy++)
                        for (int xx = 0; xx < visw; xx++) {
                            uint32_t p = fb[yy * W + xx];
                            fputc(p >> 16, f); fputc(p >> 8 & 0xff, f); fputc(p & 0xff, f);
                        }
                    fclose(f);
                }
                fprintf(stderr, "frame %d: %dx%d, cycle %llu, misses %llu, main_addr %05x\n", frame, visw, vish,
                        (unsigned long long)cyc, (unsigned long long)misses, (unsigned)top->main_addr << 1);
                frame++;
                y = 0;
            }
            if (lvbl && !last_lvbl) y = 0;
            last_hs = top->HS; last_lvbl = lvbl;
        }
    }
    delete top;
    return 0;
}
