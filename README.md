# Rastan Saga — for MEGA65

**Rastan** (Rastan Saga in Japan) is Taito's 1987 side-scrolling action game. As the barbarian Rastan, you fight your way through castles, caves and forests with sword, axe and fire sword, up to the final battle with the dragon.

This project is a **MEGA65 port of Jotego's [jtrastan](https://github.com/jotego/jtcores/tree/master/cores/rastan) FPGA core** (part of JTCORES). The same core also runs Operation Wolf, which has its own MEGA65 port: [OperationWolf_MEGA65_r3_r6](https://github.com/sho3string/OperationWolf_MEGA65_r3_r6). The game logic comes unchanged from jtrastan, apart from one fix listed under Technical notes. The MEGA65 side adds:

- the memory layout across BRAM and HyperRAM;
- the ROM loading, with a loading screen;
- the controls;
- the on-screen menu and DIP switches.

The core uses [MiSTer2MEGA65](https://github.com/sy2002/MiSTer2MEGA65) and [QNICE-FPGA](https://github.com/sy2002/QNICE-FPGA) for MEGA65 integration, SD-card ROM loading, configuration and the on-screen menu.

## Credits

- **Jotego (Jose Tejada) and JTCORES contributors**: the jtrastan core, JTFRAME, JT5205 and the other reusable FPGA components used by this project.
- **Raki (ika-musume)**: IKAOPM, the YM2151 core.
- **Jorge Cwik (ijor)**: FX68K, the cycle-accurate 68000 core.
- **Daniel Wallner and contributors**: T80 Z80 CPU core.
- **sy2002, MJoergen and the MiSTer2MEGA65 contributors**: MEGA65 framework and related integration.
- **Taito**: the original Rastan arcade game.

This is an unofficial port, not an official Taito release.

## How to install the core

### 1. Obtain the original MAME ROMs

Supply your own **Rastan** MAME ROM set, `rastan.zip`. **ROMs are not included in this repository.**

Two sets are supported. They differ only in one main-program chip:

- `rastana` (World);
- `rastan` (World, Rev 1).

The conversion scripts read the files directly from `rastan.zip`; you do **not** need to extract the ZIP first. They find every chip by its CRC32, so the file names inside the ZIP don't matter:

| Region | CRC32 |
|---|---|
| Main CPU (68000) | `1c91dbb1`, `ecf20bdd`, `0930d4b3`, `d95ade5e`, `1857a7cb`, plus `c34b9152` (`rastana`) or `ca4702ff` (`rastan`) |
| Sound CPU (Z80) | `ee81fdd8` |
| ADPCM samples | `fd1a34cc` |
| Tiles | `cd30de19`, `54040fec`, `ab67e064`, `94737e93` |
| Sprites | `c22d94ac`, `002ccf39`, `b5632a51`, `feafca05` |

The conversion stops if a chip is missing or doesn't match, so a wrong or bad ROM set is caught before it reaches the MEGA65.

### 2. Generate the MEGA65 ROM images

Rastan's ROMs have to be interleaved and split into one file per memory region before the core can load them. Three conversion scripts are provided, and all three produce identical files:

- `rastan.ps1`: Windows PowerShell
- `rastan.sh`: Linux/macOS Bash
- `build_rastan_roms.py`: Python

The layout follows Jotego's MiSTer MRA for this game. The output is byte-identical to the matching regions of the MiSTer `.rom` file.

#### Windows / PowerShell

Place `rastan.ps1` and `rastan.zip` in the same directory and run:

```powershell
.\rastan.ps1
```

If Windows displays a warning because the script was downloaded from the Internet, unblock it first:

```powershell
Unblock-File .\rastan.ps1
```

If script execution is disabled on your system, run it once with:

```powershell
powershell -ExecutionPolicy Bypass -File .\rastan.ps1
```

The script works with Windows PowerShell 5.1 and PowerShell 7, with no extra modules.

#### Linux / macOS

Place `rastan.sh` and `rastan.zip` in the same directory. Make the script executable if necessary:

```bash
chmod +x rastan.sh
```

Then run:

```bash
./rastan.sh
```

The Bash version requires `bash` and `perl`, with the `IO::Uncompress::Unzip` and `Compress::Raw::Zlib` modules (both are part of a standard Perl installation).

#### Python

```bash
python3 build_rastan_roms.py rastan.zip
```

The Python script requires Python 3 and uses only standard-library modules.

#### Options

| | PowerShell | Bash | Python |
|---|---|---|---|
| ZIP file (default `rastan.zip`) | first argument | first argument | first argument |
| Output directory (default `arcade/rastan`) | `-Out <dir>` | `-o <dir>` | `-o <dir>` |

### 3. Generated ROM files

By default, the scripts create the directory:

```text
arcade/rastan
```

The expected files, from the `rastana` set, are:

| File | Size (bytes) | CRC32 | Contents |
|---|---:|---|---|
| `rastan_main.rom` | 393216 | `79F31756` | Main 68000 program |
| `rastan_snd.rom` | 65536 | `EE81FDD8` | Z80 sound program |
| `rastan_pcm.rom` | 65536 | `FD1A34CC` | ADPCM samples |
| `rastan_scr.rom` | 524288 | `47FC0B28` | PC080SN tiles |
| `rastan_obj.rom` | 524288 | `AE625D19` | PC090OJ sprites |

With the `rastan` set, `rastan_main.rom` has a different CRC32; the other files are the same.

### 4. Create the settings file

The core saves your on-screen menu settings in `/arcade/rastan/rastancfg`. This file must already exist, and be exactly **78 bytes** of `0xFF`; otherwise the core still runs but doesn't save settings.

On Linux/macOS, from the repository:

```bash
cd M2M/tools && ./make_config.sh rastancfg auto
```

On Windows (PowerShell), in your `arcade\rastan` folder:

```powershell
[IO.File]::WriteAllBytes("$PWD\rastancfg", [byte[]](,0xFF * 78))
```

When a new version of the core changes the menu, the size changes too: delete the old `rastancfg` and create it again. Your settings then go back to the defaults once.

### 5. Copy the ROMs to the MEGA65 SD card

Copy the generated files into this directory on your MEGA65 SD card:

```text
/arcade/rastan/
```

Your SD-card directory should look like this:

```text
/arcade/rastan/
    rastan_main.rom
    rastan_snd.rom
    rastan_pcm.rom
    rastan_scr.rom
    rastan_obj.rom
    rastancfg
```

You can use either the bottom SD card slot or the rear one. As with other MEGA65 cores, the rear SD card takes precedence when both are present.

### 6. Install the MEGA65 core

Install the Rastan `.cor` file using the standard MEGA65 core installation procedure. Use the version built for your MEGA65 hardware revision (R3/R3A, R4, R5 or R6).

### 7. Start the game

Launch the core with the ROM files present in `/arcade/rastan/`. The ROMs (about 1.5 MB) take a little while to load from the SD card; a loading screen shows the progress. Press **HELP** to open the on-screen menu for controls, display options and the original arcade DIP switches.

## Game setup

### Controls

| Game action | Joystick | Keyboard (player 1) |
|---|---|---|
| Move | Joystick | Cursor keys |
| Attack | Fire | `Z` |
| Jump | Second button (POTX on pin 9, or POTY on pin 5) | `X` |
| Start 1P / 2P | — | `1` / `2` |
| Coin 1 / Coin 2 | — | `5` / `6` |
| Service | — | `9` |
| Pause | — | `Caps Lock` |

Player 1 uses joystick port 1 and player 2 port 2. **Flip joystick ports** in the on-screen menu swaps them.

Two-button pads put their second button on either POTX or POTY, so both are accepted. A line counts only once a pad drives it. That way, an empty port doesn't hold Jump down, and `X` works with no joystick plugged in.

### DIP switches

The on-screen menu exposes Rastan's original DIP switches:

| Setting | Options |
|---|---|
| Difficulty | Easy / Medium / Hard / Hardest |
| Lives | 3 / 4 / 5 / 6 |
| Bonus life | 100k 200k 400k…, 150k 300k 600k…, 200k 400k 800k…, 250k 500k 1000k… |
| Coin A / Coin B | 1 Coin 1 Credit, 2 Coins 1 Credit, 2 Coins 3 Credits, 1 Coin 2 Credits |
| Allow continue | Off / On |
| Flip screen | Off / On |
| Cocktail cabinet | Off / On |
| Service mode | Off / On |

The coinage is Taito's older Japanese table, as in the `rastana` set.

### Video and audio

The game uses a **horizontal** screen layout (320×240). The MEGA65 framework provides HDMI and analogue video configuration through the on-screen menu, including 15 kHz modes for compatible CRT displays.

Audio comes from a **YM2151** (music) and an **MSM5205** ADPCM channel (voices and effects), as on the original board.

## Technical notes

Not everything fits in the MEGA65's FPGA block RAM:

- **HyperRAM**: the 68000 program, the Z80 program and the ADPCM samples, read through small caches.
- **Block RAM**: the tiles, sprites and all of the game's RAM.

The core runs at 53.39 MHz.

One fix to Jotego's code was needed because of HyperRAM's longer access times. It doesn't show up on MiSTer, which uses SDRAM. The model of the PC060HA, the chip that passes sound commands from the 68000 to the Z80, now follows the Z80's actual clock. After the Z80 waited for HyperRAM, its catch-up cycles could be too short for the chip to see, and the Z80 could then receive stray sound commands.

## Upstream projects and components

- [JTCORES / JTFRAME — Jotego](https://github.com/jotego/jtcores) (jtrastan, JTFRAME, JT5205)
- [IKAOPM — Raki](https://github.com/ika-musume)
- [FX68K — ijor](https://github.com/ijor/fx68k)
- [MiSTer2MEGA65](https://github.com/sy2002/MiSTer2MEGA65)
- [QNICE-FPGA](https://github.com/sy2002/QNICE-FPGA)

Individual source files keep their own copyright notices and licences. The project as a whole is GPL v3 (see `LICENSE`). IKAOPM uses a BSD-style licence; see `CORE/jotego`.

## Status and issue reports

This README describes the **Rastan (World)** sets `rastana` and `rastan`. The Japanese and US sets (Rastan Saga, `rastsaga`, `rastanu`) are not documented as supported here.

For problems with this MEGA65 port, report the following to this project's issue tracker:

- the MEGA65 revision;
- the ROM set;
- what happened, and how to reproduce it.

Please do not report MEGA65-specific problems to Jotego or the other upstream projects unless the issue also happens in their own cores.
