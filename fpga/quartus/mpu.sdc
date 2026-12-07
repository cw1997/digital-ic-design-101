# =============================================================================
# Basic timing constraints -- 50 MHz clock, 20 ns period
# Update the period here whenever CLK_FREQ is changed in rtl/mpu_top.sv.
# =============================================================================
create_clock -name clk -period 20.000 [get_ports clock_i]

derive_pll_clocks
derive_clock_uncertainty

# Asynchronous inputs (reset, UART RX) relative to the clock
set_input_delay  -clock clk -max 5.000 [get_ports {reset_ni serial_rx_i}]
set_input_delay  -clock clk -min 0.000 [get_ports {reset_ni serial_rx_i}]

# Output requirements relative to the clock
set_output_delay -clock clk -max 5.000 [get_ports {serial_tx_o frame_busy_o frame_done_o uart_rx_error_o uart_tx_busy_o}]
set_output_delay -clock clk -min 0.000 [get_ports {serial_tx_o frame_busy_o frame_done_o uart_rx_error_o uart_tx_busy_o}]
