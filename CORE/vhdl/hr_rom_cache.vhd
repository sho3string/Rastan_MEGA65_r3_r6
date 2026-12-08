----------------------------------------------------------------------------------
-- MiSTer2MEGA65 Rastan: read-only ROM access to HyperRAM for JTFRAME ROM buses
--
-- The Shell auto-loads ROM files into HyperRAM through the QNICE HyperRAM device.
-- It writes one file byte per 16-bit HyperRAM word (the byte is in bits 7..0),
-- so file byte n of a ROM that was loaded to 4k window W is at HyperRAM word
-- address W * 4096 + n.
--
-- Each client is a JTFRAME ROM bus (cs/addr in, data/ok out). Every client gets
-- its own small direct-mapped cache of G_LINES lines with 16 bytes each. A miss
-- reads the whole line with one 16-word burst. ok_o is combinational: it is
-- only high while the data on data_o belongs to the address that the client
-- presents right now, which is what JTFRAME consumers expect.
--
-- Wide clients (G_WIDE(i) = '1') read two bytes per access, as a 16-bit word
-- {byte(a+1), byte(a)} with a even. This is the little-endian byte stream order
-- of JTFRAME's SDRAM, so the ROM files are plain copies of the JTFRAME regions.
--
-- The Avalon master runs in the core clock domain. Put an avm_fifo between it
-- and the framework's hr_core_* port (HyperRAM clock domain).
--
-- Resets: the framework resets the HyperRAM controller and its arbiter together
-- with every core reset from the reset button (clk_m2m.vhd), but not with the
-- QNICE reset that also reaches rst_i. So:
--   rst_i    only invalidates the caches; a burst in flight completes normally.
--   hr_rst_i (the HyperRAM reset, synchronized to clk_i) aborts the fill in
--            progress. mega65.vhd resets the avm_fifo with it too, so no
--            command of the old session is served after the reset.
-- After a HyperRAM reset the controller needs 150 us to initialize the chip;
-- the fill simply waits for it.
--
-- done by sho3string / Claude in 2026, licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity hr_rom_cache is
   generic (
      G_NUM       : natural := 4;                     -- number of clients
      G_LINES_LD2 : natural := 3;                     -- log2 of the number of cache lines per client
      G_WIDE      : std_logic_vector(3 downto 0);     -- bit i = '1': client i reads 16-bit words
      G_BASE_0    : natural;                          -- HyperRAM word address of byte 0, client 0
      G_BASE_1    : natural;
      G_BASE_2    : natural;
      G_BASE_3    : natural
   );
   port (
      clk_i                 : in  std_logic;
      rst_i                 : in  std_logic;                      -- core reset: invalidates the caches
      hr_rst_i              : in  std_logic;                      -- HyperRAM side is in reset (synchronized
                                                                  -- to clk_i): abort the fill in progress

      -- Clients (byte addresses)
      cs_i                  : in  std_logic_vector(G_NUM-1 downto 0);
      addr_0_i              : in  std_logic_vector(19 downto 0);
      addr_1_i              : in  std_logic_vector(19 downto 0);
      addr_2_i              : in  std_logic_vector(19 downto 0);
      addr_3_i              : in  std_logic_vector(19 downto 0);
      data_0_o              : out std_logic_vector(15 downto 0);
      data_1_o              : out std_logic_vector(15 downto 0);
      data_2_o              : out std_logic_vector(15 downto 0);
      data_3_o              : out std_logic_vector(15 downto 0);
      ok_o                  : out std_logic_vector(G_NUM-1 downto 0);

      -- Avalon master (core clock domain)
      m_avm_write_o         : out std_logic;
      m_avm_read_o          : out std_logic;
      m_avm_address_o       : out std_logic_vector(31 downto 0);
      m_avm_writedata_o     : out std_logic_vector(15 downto 0);
      m_avm_byteenable_o    : out std_logic_vector( 1 downto 0);
      m_avm_burstcount_o    : out std_logic_vector( 7 downto 0);
      m_avm_readdata_i      : in  std_logic_vector(15 downto 0);
      m_avm_readdatavalid_i : in  std_logic;
      m_avm_waitrequest_i   : in  std_logic;

      -- Debug: number of cache misses (wraps)
      miss_count_o          : out std_logic_vector(15 downto 0);
      -- Debug: a line fill timed out (data words lost). Sticky until clr_i.
      clr_i                 : in  std_logic;
      error_o               : out std_logic
   );
end entity hr_rom_cache;

architecture synthesis of hr_rom_cache is

   constant C_LINE_LD2   : natural := 4;                              -- 16 bytes per line
   constant C_LINE_BYTES : natural := 2 ** C_LINE_LD2;
   constant C_LINES      : natural := 2 ** G_LINES_LD2;
   constant C_TAG_LSB    : natural := C_LINE_LD2 + G_LINES_LD2;

   subtype addr_t is unsigned(19 downto 0);
   type addr_array_t is array (0 to G_NUM-1) of addr_t;
   type base_array_t is array (0 to 3) of natural;
   constant C_BASE : base_array_t := (G_BASE_0, G_BASE_1, G_BASE_2, G_BASE_3);

   -- Cache data: client, line, byte -> flat index
   constant C_DATA_LD2 : natural := C_LINE_LD2 + G_LINES_LD2;         -- bytes per client (log2)
   type data_ram_t is array (0 to G_NUM * 2**C_DATA_LD2 - 1) of std_logic_vector(7 downto 0);
   signal data_ram : data_ram_t;

   subtype tag_t is unsigned(19 downto C_TAG_LSB);
   type tag_ram_t is array (0 to G_NUM * C_LINES - 1) of tag_t;
   signal tag_ram  : tag_ram_t;
   signal valid    : std_logic_vector(G_NUM * C_LINES - 1 downto 0) := (others => '0');

   signal addr     : addr_array_t;
   signal hit      : std_logic_vector(G_NUM-1 downto 0);

   type state_t is (IDLE_ST, REQ_ST, FILL_ST, DRAIN_ST);
   signal state     : state_t := IDLE_ST;
   signal cur       : natural range 0 to G_NUM-1 := 0;
   signal last      : natural range 0 to G_NUM-1 := 0;
   signal fill_line : unsigned(19 downto C_LINE_LD2) := (others => '0');
   signal fill_cnt  : unsigned(C_LINE_LD2-1 downto 0) := (others => '0');
   signal timeout   : unsigned(16 downto 0) := (others => '0');
   signal misses    : unsigned(15 downto 0) := (others => '0');
   signal error     : std_logic := '0';

   signal read      : std_logic := '0';

   -- Cache data write port
   signal ram_we    : std_logic;
   signal ram_waddr : natural range 0 to G_NUM * 2**(4 + G_LINES_LD2) - 1;
   signal address   : unsigned(31 downto 0) := (others => '0');

   function line_of(a : addr_t) return natural is
   begin
      return to_integer(a(C_TAG_LSB-1 downto C_LINE_LD2));
   end function line_of;

begin

   addr(0) <= unsigned(addr_0_i);
   addr(1) <= unsigned(addr_1_i) when G_NUM > 1 else (others => '0');
   addr(2) <= unsigned(addr_2_i) when G_NUM > 2 else (others => '0');
   addr(3) <= unsigned(addr_3_i) when G_NUM > 3 else (others => '0');

   ---------------------------------------------------------------------------
   -- Hit detection and data output (combinational)
   ---------------------------------------------------------------------------

   g_client : for i in 0 to G_NUM-1 generate
      signal line_idx : natural range 0 to G_NUM * C_LINES - 1;
      signal byte_lo  : natural range 0 to data_ram_t'high;
      signal byte_hi  : natural range 0 to data_ram_t'high;
      signal dout     : std_logic_vector(15 downto 0);
   begin
      line_idx <= i * C_LINES + line_of(addr(i));
      byte_lo  <= i * 2**C_DATA_LD2 + to_integer(addr(i)(C_DATA_LD2-1 downto 1) & '0') when G_WIDE(i) = '1' else
                  i * 2**C_DATA_LD2 + to_integer(addr(i)(C_DATA_LD2-1 downto 0));
      byte_hi  <= i * 2**C_DATA_LD2 + to_integer(addr(i)(C_DATA_LD2-1 downto 1) & '1');

      -- A line that is being filled is not valid, so it never produces a hit
      hit(i)   <= '1' when valid(line_idx) = '1' and tag_ram(line_idx) = addr(i)(19 downto C_TAG_LSB) else '0';
      ok_o(i)  <= cs_i(i) and hit(i);

      dout     <= data_ram(byte_hi) & data_ram(byte_lo) when G_WIDE(i) = '1' else
                  x"00" & data_ram(byte_lo);

      g_d0 : if i = 0 generate data_0_o <= dout; end generate g_d0;
      g_d1 : if i = 1 generate data_1_o <= dout; end generate g_d1;
      g_d2 : if i = 2 generate data_2_o <= dout; end generate g_d2;
      g_d3 : if i = 3 generate data_3_o <= dout; end generate g_d3;
   end generate g_client;

   g_unused_1 : if G_NUM < 2 generate data_1_o <= (others => '0'); end generate g_unused_1;
   g_unused_2 : if G_NUM < 3 generate data_2_o <= (others => '0'); end generate g_unused_2;
   g_unused_3 : if G_NUM < 4 generate data_3_o <= (others => '0'); end generate g_unused_3;

   ---------------------------------------------------------------------------
   -- Line fill state machine
   ---------------------------------------------------------------------------

   m_avm_write_o      <= '0';
   m_avm_writedata_o  <= (others => '0');
   m_avm_byteenable_o <= "11";
   m_avm_burstcount_o <= std_logic_vector(to_unsigned(C_LINE_BYTES, 8));
   m_avm_read_o       <= read;
   m_avm_address_o    <= std_logic_vector(address);
   miss_count_o       <= std_logic_vector(misses);
   error_o            <= error;

   -- Separate process so that synthesis infers distributed RAM for the data
   ram_we    <= m_avm_readdatavalid_i when state = FILL_ST else '0';
   ram_waddr <= cur * 2**C_DATA_LD2 + to_integer(fill_line(C_TAG_LSB-1 downto C_LINE_LD2) & fill_cnt);

   p_data_ram : process (clk_i)
   begin
      if rising_edge(clk_i) then
         if ram_we = '1' then
            data_ram(ram_waddr) <= m_avm_readdata_i(7 downto 0);
         end if;
      end if;
   end process p_data_ram;

   p_fsm : process (clk_i)
      variable sel   : integer range -1 to G_NUM-1;
      variable cand  : natural range 0 to G_NUM-1;
      variable lidx  : natural range 0 to G_NUM * C_LINES - 1;
   begin
      if rising_edge(clk_i) then
         case state is

            when IDLE_ST =>
               -- Round robin, starting after the client served last
               sel := -1;
               for k in 1 to G_NUM loop
                  cand := (last + k) mod G_NUM;
                  if sel = -1 and cs_i(cand) = '1' and hit(cand) = '0' then
                     sel := cand;
                  end if;
               end loop;

               if sel /= -1 and rst_i = '0' and hr_rst_i = '0' then
                  cur       <= sel;
                  last      <= sel;
                  fill_line <= addr(sel)(19 downto C_LINE_LD2);
                  valid(sel * C_LINES + line_of(addr(sel))) <= '0';
                  address   <= to_unsigned(C_BASE(sel), 32) +
                               resize(addr(sel)(19 downto C_LINE_LD2) & to_unsigned(0, C_LINE_LD2), 32);
                  read      <= '1';
                  misses    <= misses + 1;
                  state     <= REQ_ST;
               end if;

            when REQ_ST =>
               if m_avm_waitrequest_i = '0' then
                  read     <= '0';
                  fill_cnt <= (others => '0');
                  timeout  <= (others => '0');
                  state    <= FILL_ST;
               end if;

            when FILL_ST =>
               timeout <= timeout + 1;
               if m_avm_readdatavalid_i = '1' then
                  timeout  <= (others => '0');
                  fill_cnt <= fill_cnt + 1;
                  if fill_cnt = C_LINE_BYTES - 1 then
                     lidx := cur * C_LINES + to_integer(fill_line(C_TAG_LSB-1 downto C_LINE_LD2));
                     tag_ram(lidx) <= fill_line(19 downto C_TAG_LSB);
                     valid(lidx)   <= not rst_i;
                     state         <= IDLE_ST;
                  end if;
               elsif timeout = 2**16 - 1 then
                  -- Words of the burst never arrived within 1.2 ms. This must not happen: a
                  -- HyperRAM reset is handled with hr_rst_i, and the HyperRAM controller's
                  -- initialization after a reset takes 150 us. Lost words point to an
                  -- overflow of the avm_fifo read FIFO.
                  timeout <= (others => '0');
                  error   <= '1';
                  state   <= DRAIN_ST;
               end if;

            when DRAIN_ST =>
               -- Throw away late data words until the bus has been quiet for 64 cycles
               timeout <= timeout + 1;
               if m_avm_readdatavalid_i = '1' then
                  timeout <= (others => '0');
               elsif timeout = 63 then
                  state   <= IDLE_ST;
               end if;

         end case;

         if rst_i = '1' then
            valid <= (others => '0');
         end if;
         -- The HyperRAM controller, its arbiter and the avm_fifo (mega65.vhd) are reset together
         -- with the core reset: a burst in flight is lost and queued commands are flushed.
         if hr_rst_i = '1' then
            valid   <= (others => '0');
            read    <= '0';
            timeout <= (others => '0');
            state   <= IDLE_ST;
         end if;
         if clr_i = '1' then
            error <= '0';
         end if;
      end if;
   end process p_fsm;

end architecture synthesis;
