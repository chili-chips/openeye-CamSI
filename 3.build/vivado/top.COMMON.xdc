#========================================================================
# openeye-CamSI * NLnet-sponsored open-source core for Camera I/F with ISP
#  Common part of constraints
#========================================================================

#-------------------------------------------------------------------------
# Configuration options
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property CFGBVS VCCO [current_design]  

#-------------------------------------------------------------------------
# Clocks

# 100MHz external clock
create_clock -period 10.000 -name sys_clk_pin -waveform {0.000 5.000} -add [get_ports clk_ext]  

# 720MHz CSI 4-lane clock
#create_clock -period 1.388 -name cam_dphy_clk -waveform {0.000 0.694} -add [get_ports {cam_dphy_clk[1]}]

# 456MHz CSI 2-lane clock
create_clock -period 2.190 -name cam_dphy_clk -waveform {0.000 1.095} -add [get_ports {cam_dphy_clk[1]}]

set_property CLOCK_DEDICATED_ROUTE FALSE [get_nets u_csi_rx_top/u_phy_clk/dphy_clk_in]

# The CSI byte clock: BUFR u_clkdiv divides the D-PHY clock by 4 (Vivado
# derives it too; named here for the clock group below)
create_generated_clock -name cam_byte_clk -source [get_pins u_csi_rx_top/u_phy_clk/u_clkdiv/I] -divide_by 4 [get_pins u_csi_rx_top/u_phy_clk/u_clkdiv/O]

# The camera clocks come from the sensor: asynchronous to every other clock.
# Those are made from clk_ext (sys_clk_pin) by the main MMCM and, from its
# clk_100, by the HDMI MMCM: related, and timed as such. Each crossing from
# or into the camera clocks has a synchronizer (cdc_sync) or goes through
# the asynchronous FIFO of rgb2hdmi
set_clock_groups -name cam_async -asynchronous -group [get_clocks {cam_dphy_clk cam_byte_clk}]

# rgb2hdmi's asynchronous FIFO (afifo_ctrl.sv): each side takes the other's
# Gray-coded pointer through two flops. The clock group above removes the
# timing of these paths; a Gray pointer still needs its bits to arrive within
# one period of the faster of the two clocks, or a reader can see two bits
# change at once. The bound comes from the clocks themselves: the byte clock
# (8.76 ns for 2-lane CSI) and the pixel clock (13.47 ns at 720p60, 7.48 ns
# at 1080p60)
set afifo u_rgb2hdmi/u_afifo/u_afifo_ctrl
set afifo_skew [expr {min([get_property PERIOD [get_clocks -of_objects [get_cells $afifo/wgray_reg[0]]]], [get_property PERIOD [get_clocks -of_objects [get_cells $afifo/rgray_reg[0]]]])}]
set_bus_skew -from [get_cells $afifo/rgray_reg[*]] -to [get_cells $afifo/wq1_rgray_reg[*]] $afifo_skew
set_bus_skew -from [get_cells $afifo/wgray_reg[*]] -to [get_cells $afifo/rq1_wgray_reg[*]] $afifo_skew

#-------------------------------------------------------------------------
# Async
#set_false_path -from [get_pins u_clkrst_gen/u_pll_top/srst_reg/C] #               -to   [get_pins u_csi_rx_top/u_clk_det/byte_clk_fail_reg/PRE]

#set_false_path -from [get_pins {u_clkrst_gen/srst_reg[1]/C}] #               -to   [get_pins u_csi_rx_top/u_clk_det/reset_in_demet_reg/D]

#set_false_path -from [get_pins u_clkrst_gen/u_pll_top/srst_reg_replica/C] #               -to   [get_pins {u_clkrst_gen/srst_reg[1]/PRE}]


#-------------------------------------------------------------------------
# I/O delays
#FIXME--|  set_input_delay  -max 0 [all_inputs]
#FIXME--|  set_input_delay  -min 2 [all_inputs]
#FIXME--|
#FIXME--|  set_output_delay -max 0 [all_outputs]
#FIXME--|  set_output_delay -min 2 [all_outputs]


#========================================================================
# End-of-File
#========================================================================




