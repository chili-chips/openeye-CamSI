# SPDX-FileCopyrightText: 2024 Chili.CHIPS*ba
#
# SPDX-License-Identifier: BSD-3-Clause

# Model of the two MMCMs (fpga_pll_top, fpga_pll_hdmi): under COCOTB_SIM the
# RTL leaves their outputs to cocotb. Same settings as the RTL, 100 MHz in.

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import Timer

class fpga_pll():
    def __init__(self, dut, pll):

        if pll == 'top':
            divclk_divide = 5           # Master division value (1-106)
            clkfbout_mult_f = 49.875    # Multiply value for all CLKOUT (2.000-64.000)
            self.start_up_time = 3595   # ns
            self.lock_time = 9258.75    # ns
            p = dut.u_clkrst_gen.u_pll_top
            # CLKOUT1 = clk_100 (divide 10: 99.75 MHz), CLKOUT2 = clk_200
            # (199.5 MHz); CLKOUT3/4 (125 MHz) are not used by the design
            outs = [(p.uclk_out1, 10), (p.uclk_out2, 5)]
            self.lock = p.pll_lock

        if pll == 'hdmi':
            divclk_divide = 3           # Master division value (1-106)
            clkfbout_mult_f = 38.750    # Multiply value for all CLKOUT (2.000-64.000)
            self.start_up_time = 4635   # ns
            self.lock_time = 5707.5     # ns
            p = dut.u_hdmi_top.u_hdmi_backend.u_fpga_pll_hdmi
            # CLKOUT0 = 5x pixel clock, CLKOUT2 = pixel clock (720p60)
            outs = [(p.uclk_pix5, 3), (p.uclk_pix, 15)]
            self.lock = p.pll_lock

        ref_clk = 100 # MHz
        vco = ref_clk * clkfbout_mult_f / divclk_divide
        # period in ns, rounded to an even number of ps (the simulator step)
        self.clks = [(sig, 2 * round(1e3 * div / vco / 2, 3)) for sig, div in outs]

        cocotb.start_soon(self.pll_clks())
        cocotb.start_soon(self.pll_lock())

    async def pll_lock(self):
        self.lock.value = 0
        await Timer(self.lock_time, unit='ns')
        self.lock.value = 1

    async def pll_clks(self):
        await Timer(self.start_up_time, unit='ns')
        for sig, period in self.clks:
            cocotb.start_soon(Clock(sig, period, unit="ns").start())
