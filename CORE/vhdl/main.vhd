----------------------------------------------------------------------------------
-- MiSTer2MEGA65 Framework
--
-- Wrapper for the MiSTer core that runs exclusively in the core's clock domain
--
-- Rastan (Taito 1987): Jotego's jtrastan core
--
--   CPU code, sound code and ADPCM samples: HyperRAM (hr_rom_cache.vhd)
--   Tile and sprite graphics:               BRAM, loaded by QNICE
--   Work RAM, video RAMs:                   BRAM (jtrastan_m65.v)
--
-- MiSTer2MEGA65 done by sy2002 and MJoergen in 2022 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

library work;
use work.video_modes_pkg.all;
use work.globals.all;

entity main is
   generic (
      G_VDNUM                 : natural                     -- amount of virtual drives
   );
   port (
      clk_main_i              : in  std_logic;
      reset_soft_i            : in  std_logic;
      reset_hard_i            : in  std_logic;
      pause_i                 : in  std_logic;

      -- MiSTer core main clock speed:
      -- Make sure you pass very exact numbers here, because they are used for avoiding clock drift at derived clocks
      clk_main_speed_i        : in  natural;

      -- Video output (native 320x240, 5 bits per colour)
      video_ce_o              : out std_logic;
      video_ce_ovl_o          : out std_logic;
      video_red_o             : out std_logic_vector(4 downto 0);
      video_green_o           : out std_logic_vector(4 downto 0);
      video_blue_o            : out std_logic_vector(4 downto 0);
      video_vs_o              : out std_logic;
      video_hs_o              : out std_logic;
      video_hblank_o          : out std_logic;
      video_vblank_o          : out std_logic;

      -- Audio output (Signed PCM)
      audio_left_o            : out signed(15 downto 0);
      audio_right_o           : out signed(15 downto 0);

      -- M2M Keyboard interface
      kb_key_num_i            : in  integer range 0 to 79;    -- cycles through all MEGA65 keys
      kb_key_pressed_n_i      : in  std_logic;                -- low active: debounced feedback: is kb_key_num_i pressed right now?

      -- MEGA65 joysticks and paddles/mouse/potentiometers
      joy_1_up_n_i            : in  std_logic;
      joy_1_down_n_i          : in  std_logic;
      joy_1_left_n_i          : in  std_logic;
      joy_1_right_n_i         : in  std_logic;
      joy_1_fire_n_i          : in  std_logic;

      joy_2_up_n_i            : in  std_logic;
      joy_2_down_n_i          : in  std_logic;
      joy_2_left_n_i          : in  std_logic;
      joy_2_right_n_i         : in  std_logic;
      joy_2_fire_n_i          : in  std_logic;

      pot1_x_i                : in  std_logic_vector(7 downto 0);
      pot1_y_i                : in  std_logic_vector(7 downto 0);
      pot2_x_i                : in  std_logic_vector(7 downto 0);
      pot2_y_i                : in  std_logic_vector(7 downto 0);

      -- On-Screen-Menu selections (core clock domain)
      osm_control_i           : in  std_logic_vector(255 downto 0);

      -- ROM download from QNICE into BRAM (QNICE clock domain)
      dn_clk_i                : in  std_logic;
      dn_addr_i               : in  std_logic_vector(18 downto 0);   -- byte offset within the file
      dn_data_i               : in  std_logic_vector(7 downto 0);
      dn_scr_wr_i             : in  std_logic;
      dn_obj_wr_i             : in  std_logic;

      -- HyperRAM: Avalon master in the core clock domain (mega65.vhd adds the clock domain crossing)
      hr_reset_i              : in  std_logic;                      -- HyperRAM reset, synchronized to clk_main_i
      hr_write_o              : out std_logic;
      hr_read_o               : out std_logic;
      hr_address_o            : out std_logic_vector(31 downto 0);
      hr_writedata_o          : out std_logic_vector(15 downto 0);
      hr_byteenable_o         : out std_logic_vector( 1 downto 0);
      hr_burstcount_o         : out std_logic_vector( 7 downto 0);
      hr_readdata_i           : in  std_logic_vector(15 downto 0);
      hr_readdatavalid_i      : in  std_logic;
      hr_waitrequest_i        : in  std_logic;
      hr_error_o              : out std_logic                       -- a HyperRAM line fill timed out (debug)
   );
end entity main;

architecture synthesis of main is

-- Keyboard: low active, one bit per MEGA65 key number (see keyboard.vhd)
signal keyboard_n        : std_logic_vector(79 downto 0);

constant m65_1           : integer := 56; -- Player 1 start
constant m65_2           : integer := 59; -- Player 2 start
constant m65_5           : integer := 16; -- Coin 1
constant m65_6           : integer := 19; -- Coin 2
constant m65_9           : integer := 32; -- Service
constant m65_up_crsr     : integer := 73; -- Up
constant m65_vert_crsr   : integer := 7;  -- Down
constant m65_left_crsr   : integer := 74; -- Left
constant m65_horz_crsr   : integer := 2;  -- Right
constant m65_z           : integer := 12; -- Slash (button 1)
constant m65_x           : integer := 23; -- Jump  (button 2)
constant m65_capslock    : integer := 72; -- Pause

signal reset             : std_logic;

-- Cabinet
signal cab_1p            : std_logic_vector(1 downto 0);
signal coin              : std_logic_vector(1 downto 0);
signal joystick1         : std_logic_vector(5 downto 0);
signal joystick2         : std_logic_vector(5 downto 0);
signal dsw_a             : std_logic_vector(7 downto 0);
signal dsw_b             : std_logic_vector(7 downto 0);
signal fire2_1_n         : std_logic;
signal fire2_2_n         : std_logic;
-- POTX button 2: only trusted once the line has been seen high (something drives it)
-- index: 1 = port 1 POTX, 2 = port 2 POTX, 3 = port 1 POTY, 4 = port 2 POTY
signal pot_armed         : std_logic_vector(1 to 4) := "0000";
type pot_cnt_t is array (1 to 4) of unsigned(24 downto 0);
signal pot_low_cnt       : pot_cnt_t := (others => (others => '0'));

-- Video
signal pxl_cen           : std_logic;
signal pxl2_cen          : std_logic;
signal lhbl              : std_logic;
signal lvbl              : std_logic;

-- ROM buses (JTFRAME naming)
signal main_addr         : std_logic_vector(18 downto 1);
signal main_cs           : std_logic;
signal main_data         : std_logic_vector(15 downto 0);
signal main_ok           : std_logic;
signal snd_addr          : std_logic_vector(15 downto 0);
signal snd_cs            : std_logic;
signal snd_data16        : std_logic_vector(15 downto 0);
signal snd_ok            : std_logic;
signal pcm0_addr         : std_logic_vector(18 downto 0);
signal pcm0_cs           : std_logic;
signal pcm0_data16       : std_logic_vector(15 downto 0);
signal pcm0_ok           : std_logic;
signal pcm1_addr         : std_logic_vector(18 downto 0);
signal pcm1_cs           : std_logic;
signal pcm1_data16       : std_logic_vector(15 downto 0);
signal pcm1_ok           : std_logic;
signal scr0_addr         : std_logic_vector(19 downto 2);
signal scr0_cs           : std_logic;
signal scr0_data         : std_logic_vector(31 downto 0);
signal scr0_ok           : std_logic;
signal scr1_addr         : std_logic_vector(19 downto 2);
signal scr1_cs           : std_logic;
signal scr1_data         : std_logic_vector(31 downto 0);
signal scr1_ok           : std_logic;
signal obj_addr          : std_logic_vector(19 downto 2);
signal obj_cs            : std_logic;
signal obj_data          : std_logic_vector(31 downto 0);
signal obj_ok            : std_logic;

signal hr_cs             : std_logic_vector(3 downto 0);
signal hr_ok             : std_logic_vector(3 downto 0);

-- Tile ROM: one BRAM port, shared by the two PC080SN layers
signal scr_rom_addr      : std_logic_vector(16 downto 0);
signal scr_rom_q         : std_logic_vector(31 downto 0);
signal scr_turn          : std_logic := '0';
signal scr_turn_d        : std_logic := '0';
signal scr_tag0          : std_logic_vector(18 downto 2) := (others => '1');
signal scr_tag1          : std_logic_vector(18 downto 2) := (others => '1');
signal scr_issue_addr    : std_logic_vector(18 downto 2);
signal scr_pending       : std_logic_vector(18 downto 2) := (others => '1');
signal scr0_q            : std_logic_vector(31 downto 0);
signal scr1_q            : std_logic_vector(31 downto 0);
signal scr_val0          : std_logic := '0';
signal scr_val1          : std_logic := '0';

-- Sprite ROM
signal obj_rom_q         : std_logic_vector(31 downto 0);
signal obj_tag           : std_logic_vector(18 downto 2) := (others => '1');
signal obj_val           : std_logic := '0';

begin

   reset <= reset_soft_i or reset_hard_i;

   ---------------------------------------------------------------------------------------------
   -- Inputs (all active low, JTFRAME convention)
   ---------------------------------------------------------------------------------------------

   -- Second fire button: MEGA65 joysticks have one button, so like in the other ports the
   -- paddle lines can act as button 2 (two-button pads). Pads differ in which line they use,
   -- so both POTX (pin 9) and POTY (pin 5) are accepted: pressed = the line reads below 128.
   -- An empty port also reads below 128 (nothing pulls the line up), which held button 2 down
   -- for good, so the X key could not press it again. So each line only counts once it has
   -- been seen at 128 or above (a pad drives it), and stops counting after it has stayed low
   -- for about 0.3 s (pad unplugged, or button held that long) until it goes high again.
   p_pot_buttons : process (clk_main_i)
      variable v : std_logic;
   begin
      if rising_edge(clk_main_i) then
         for i in 1 to 4 loop
            case i is
               when 1      => v := pot1_x_i(7);
               when 2      => v := pot2_x_i(7);
               when 3      => v := pot1_y_i(7);
               when others => v := pot2_y_i(7);
            end case;
            if v = '1' then
               pot_armed(i)   <= '1';
               pot_low_cnt(i) <= (others => '0');
            elsif pot_low_cnt(i)(24) = '1' then     -- 2^24 cycles = about 0.3 s at 53 MHz
               pot_armed(i)   <= '0';
            else
               pot_low_cnt(i) <= pot_low_cnt(i) + 1;
            end if;
         end loop;
      end if;
   end process p_pot_buttons;

   fire2_1_n <= '0' when (pot1_x_i(7) = '0' and pot_armed(1) = '1') or
                         (pot1_y_i(7) = '0' and pot_armed(3) = '1') else '1';
   fire2_2_n <= '0' when (pot2_x_i(7) = '0' and pot_armed(2) = '1') or
                         (pot2_y_i(7) = '0' and pot_armed(4) = '1') else '1';

   -- {button 2, button 1, up, down, left, right}
   joystick1 <= (keyboard_n(m65_x) and fire2_1_n) &
                (joy_1_fire_n_i  and keyboard_n(m65_z)) &
                (joy_1_up_n_i    and keyboard_n(m65_up_crsr)) &
                (joy_1_down_n_i  and keyboard_n(m65_vert_crsr)) &
                (joy_1_left_n_i  and keyboard_n(m65_left_crsr)) &
                (joy_1_right_n_i and keyboard_n(m65_horz_crsr));

   joystick2 <= fire2_2_n &
                joy_2_fire_n_i &
                joy_2_up_n_i &
                joy_2_down_n_i &
                joy_2_left_n_i &
                joy_2_right_n_i;

   cab_1p    <= keyboard_n(m65_2) & keyboard_n(m65_1);
   coin      <= keyboard_n(m65_6) & keyboard_n(m65_5);

   ---------------------------------------------------------------------------------------------
   -- DIP switches (values as the 68000 reads them, see MAME taito/rastan.cpp, set rastana)
   ---------------------------------------------------------------------------------------------

   -- DSWA: 0 cabinet (0=upright), 1 flip (0=on), 2 service mode (0=on), 3 unused,
   --       5..4 coin A, 7..6 coin B
   dsw_a(0) <= osm_control_i(C_MENU_COCKTAIL);
   dsw_a(1) <= not osm_control_i(C_MENU_FLIP);
   dsw_a(2) <= not osm_control_i(C_MENU_SERVICE);
   dsw_a(3) <= '1';
   dsw_a(5 downto 4) <= "01" when osm_control_i(C_MENU_COINA_2C1C) = '1' else
                        "00" when osm_control_i(C_MENU_COINA_2C3C) = '1' else
                        "10" when osm_control_i(C_MENU_COINA_1C2C) = '1' else
                        "11";
   dsw_a(7 downto 6) <= "01" when osm_control_i(C_MENU_COINB_2C1C) = '1' else
                        "00" when osm_control_i(C_MENU_COINB_2C3C) = '1' else
                        "10" when osm_control_i(C_MENU_COINB_1C2C) = '1' else
                        "11";

   -- DSWB: 1..0 difficulty, 3..2 bonus life, 5..4 lives, 6 continue (1=on), 7 unused
   dsw_b(1 downto 0) <= "10" when osm_control_i(C_MENU_DIFF_EASY)    = '1' else
                        "01" when osm_control_i(C_MENU_DIFF_HARD)    = '1' else
                        "00" when osm_control_i(C_MENU_DIFF_HARDEST) = '1' else
                        "11";
   dsw_b(3 downto 2) <= "10" when osm_control_i(C_MENU_BONUS_150K) = '1' else
                        "01" when osm_control_i(C_MENU_BONUS_200K) = '1' else
                        "00" when osm_control_i(C_MENU_BONUS_250K) = '1' else
                        "11";
   dsw_b(5 downto 4) <= "10" when osm_control_i(C_MENU_LIVES_4) = '1' else
                        "01" when osm_control_i(C_MENU_LIVES_5) = '1' else
                        "00" when osm_control_i(C_MENU_LIVES_6) = '1' else
                        "11";
   dsw_b(6) <= osm_control_i(C_MENU_CONTINUE);
   dsw_b(7) <= '1';

   ---------------------------------------------------------------------------------------------
   -- The game
   ---------------------------------------------------------------------------------------------

   i_game : entity work.jtrastan_m65
      port map (
         rst            => reset,
         clk            => clk_main_i,

         pxl_cen        => pxl_cen,
         pxl2_cen       => pxl2_cen,
         red            => video_red_o,
         green          => video_green_o,
         blue           => video_blue_o,
         LHBL           => lhbl,
         LVBL           => lvbl,
         HS             => video_hs_o,
         VS             => video_vs_o,

         snd_left       => audio_left_o,
         snd_right      => audio_right_o,

         cab_1p         => cab_1p,
         coin           => coin,
         joystick1      => joystick1,
         joystick2      => joystick2,
         service        => keyboard_n(m65_9),
         tilt           => '1',
         dip_test       => '1',
         dip_pause      => keyboard_n(m65_capslock) and not pause_i,
         dipsw          => dsw_b & dsw_a,
         dip_flip       => open,
         gun_x          => (others => '0'),
         gun_y          => (others => '0'),

         main_addr      => main_addr,
         main_cs        => main_cs,
         main_data      => main_data,
         main_ok        => main_ok,
         snd_addr       => snd_addr,
         snd_cs         => snd_cs,
         snd_data       => snd_data16(7 downto 0),
         snd_ok         => snd_ok,
         pcm0_addr      => pcm0_addr,
         pcm0_cs        => pcm0_cs,
         pcm0_data      => pcm0_data16(7 downto 0),
         pcm0_ok        => pcm0_ok,
         pcm1_addr      => pcm1_addr,
         pcm1_cs        => pcm1_cs,
         pcm1_data      => pcm1_data16(7 downto 0),
         pcm1_ok        => pcm1_ok,
         scr0rom_addr   => scr0_addr,
         scr0rom_cs     => scr0_cs,
         scr0rom_data   => scr0_data,
         scr0rom_ok     => scr0_ok,
         scr1rom_addr   => scr1_addr,
         scr1rom_cs     => scr1_cs,
         scr1rom_data   => scr1_data,
         scr1rom_ok     => scr1_ok,
         orom_addr      => obj_addr,
         orom_cs        => obj_cs,
         orom_data      => obj_data,
         orom_ok        => obj_ok
      ); -- i_game

   video_ce_o     <= pxl_cen;
   video_ce_ovl_o <= pxl2_cen;       -- OSM overlay runs at the scandoubled pixel rate (640 x 480)
   video_hblank_o <= not lhbl;
   video_vblank_o <= not lvbl;

   ---------------------------------------------------------------------------------------------
   -- CPU code, sound code and ADPCM samples from HyperRAM
   ---------------------------------------------------------------------------------------------

   hr_cs <= pcm1_cs & pcm0_cs & snd_cs & main_cs;

   main_ok <= hr_ok(0);
   snd_ok  <= hr_ok(1);
   pcm0_ok <= hr_ok(2);
   pcm1_ok <= hr_ok(3);

   i_hr_rom_cache : entity work.hr_rom_cache
      generic map (
         G_NUM       => 4,
         G_LINES_LD2 => 3,                                          -- 8 lines x 16 bytes per client
         G_WIDE      => "0001",                                     -- the 68000 reads 16-bit words
         G_BASE_0    => to_integer(unsigned(C_HMAP_RASTAN_MAIN)) * 4096,
         G_BASE_1    => to_integer(unsigned(C_HMAP_RASTAN_SND))  * 4096,
         G_BASE_2    => to_integer(unsigned(C_HMAP_RASTAN_PCM))  * 4096,
         G_BASE_3    => to_integer(unsigned(C_HMAP_RASTAN_PCM))  * 4096
      )
      port map (
         clk_i                 => clk_main_i,
         rst_i                 => reset,
         hr_rst_i              => hr_reset_i,
         cs_i                  => hr_cs,
         addr_0_i              => '0' & main_addr & '0',            -- word address -> byte address
         addr_1_i              => x"0" & snd_addr,
         addr_2_i              => '0' & pcm0_addr,
         addr_3_i              => '0' & pcm1_addr,
         data_0_o              => main_data,
         data_1_o              => snd_data16,
         data_2_o              => pcm0_data16,
         data_3_o              => pcm1_data16,
         ok_o                  => hr_ok,
         m_avm_write_o         => hr_write_o,
         m_avm_read_o          => hr_read_o,
         m_avm_address_o       => hr_address_o,
         m_avm_writedata_o     => hr_writedata_o,
         m_avm_byteenable_o    => hr_byteenable_o,
         m_avm_burstcount_o    => hr_burstcount_o,
         m_avm_readdata_i      => hr_readdata_i,
         m_avm_readdatavalid_i => hr_readdatavalid_i,
         m_avm_waitrequest_i   => hr_waitrequest_i,
         miss_count_o          => open,
         clr_i                 => reset_hard_i,
         error_o               => hr_error_o
      ); -- i_hr_rom_cache

   ---------------------------------------------------------------------------------------------
   -- Tile ROM (PC080SN, 512 kB) in BRAM
   --
   -- Each 32-bit word is {byte 4n+3, 4n+2, 4n+1, 4n} of rastan_scr.rom, i.e. one BRAM per byte lane.
   -- The two scroll layers share port A: on alternate clock cycles the port reads for layer 0
   -- and for layer 1. *_ok is only high while the stored data matches the current address.
   ---------------------------------------------------------------------------------------------

   scr_issue_addr <= scr0_addr(18 downto 2) when scr_turn = '0' else scr1_addr(18 downto 2);
   scr_rom_addr   <= scr_issue_addr;

   p_scr_arb : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         scr_turn    <= not scr_turn;
         scr_turn_d  <= scr_turn;
         scr_pending <= scr_issue_addr;

         -- The BRAM output belongs to the address issued in the previous cycle. Data and tag
         -- are stored together, so a layer's tag always describes its data register.
         if scr_turn_d = '0' then
            scr0_q   <= scr_rom_q;
            scr_tag0 <= scr_pending;
            scr_val0 <= '1';
         else
            scr1_q   <= scr_rom_q;
            scr_tag1 <= scr_pending;
            scr_val1 <= '1';
         end if;

         if reset = '1' then
            scr_val0 <= '0';
            scr_val1 <= '0';
         end if;
      end if;
   end process p_scr_arb;

   scr0_data <= scr0_q;
   scr1_data <= scr1_q;
   scr0_ok   <= scr0_cs and scr_val0 when scr_tag0 = scr0_addr(18 downto 2) else '0';
   scr1_ok   <= scr1_cs and scr_val1 when scr_tag1 = scr1_addr(18 downto 2) else '0';

   g_scr_rom : for lane in 0 to 3 generate
      signal dn_we : std_logic;
   begin
      dn_we <= dn_scr_wr_i when unsigned(dn_addr_i(1 downto 0)) = lane else '0';

      i_scr_rom : entity work.dualport_2clk_ram
         generic map (
            ADDR_WIDTH => 17,
            DATA_WIDTH => 8,
            FALLING_A  => false,
            FALLING_B  => true                                      -- QNICE port
         )
         port map (
            clock_a    => clk_main_i,
            address_a  => scr_rom_addr,
            q_a        => scr_rom_q(8*lane+7 downto 8*lane),

            clock_b    => dn_clk_i,
            address_b  => dn_addr_i(18 downto 2),
            data_b     => dn_data_i,
            wren_b     => dn_we,
            q_b        => open
         ); -- i_scr_rom
   end generate g_scr_rom;

   ---------------------------------------------------------------------------------------------
   -- Sprite ROM (PC090OJ, 512 kB) in BRAM, same layout as the tile ROM, single client
   ---------------------------------------------------------------------------------------------

   p_obj : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         obj_tag <= obj_addr(18 downto 2);
         obj_val <= not reset;
      end if;
   end process p_obj;

   obj_data <= obj_rom_q;
   obj_ok   <= obj_cs and obj_val when obj_tag = obj_addr(18 downto 2) else '0';

   g_obj_rom : for lane in 0 to 3 generate
      signal dn_we : std_logic;
   begin
      dn_we <= dn_obj_wr_i when unsigned(dn_addr_i(1 downto 0)) = lane else '0';

      i_obj_rom : entity work.dualport_2clk_ram
         generic map (
            ADDR_WIDTH => 17,
            DATA_WIDTH => 8,
            FALLING_A  => false,
            FALLING_B  => true                                      -- QNICE port
         )
         port map (
            clock_a    => clk_main_i,
            address_a  => obj_addr(18 downto 2),
            q_a        => obj_rom_q(8*lane+7 downto 8*lane),

            clock_b    => dn_clk_i,
            address_b  => dn_addr_i(18 downto 2),
            data_b     => dn_data_i,
            wren_b     => dn_we,
            q_b        => open
         ); -- i_obj_rom
   end generate g_obj_rom;

   ---------------------------------------------------------------------------------------------
   -- Keyboard
   ---------------------------------------------------------------------------------------------

   i_keyboard : entity work.keyboard
      port map (
         clk_main_i      => clk_main_i,
         key_num_i       => kb_key_num_i,
         key_pressed_n_i => kb_key_pressed_n_i,
         example_n_o     => keyboard_n
      ); -- i_keyboard

end architecture synthesis;
