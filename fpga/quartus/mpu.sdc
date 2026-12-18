# =============================================================================
# Timing constraints -- combinational design, no clock
# -----------------------------------------------------------------------------
# mpu_top has no clock, reset, or serial interface.  A/B are parallel inputs
# and C is a parallel output; the path delay is just the AND-gate propagation
# plus FPGA routing.  If your board flow requires a path-based constraint,
# uncomment the example below and adjust the budget for your device.
# =============================================================================

# set_max_delay 10.000 -from [get_ports {matrix_a_i[*] matrix_b_i[*]}] -to [get_ports {matrix_result_o[*]}]
# set_min_delay 0.000  -from [get_ports {matrix_a_i[*] matrix_b_i[*]}] -to [get_ports {matrix_result_o[*]}]
