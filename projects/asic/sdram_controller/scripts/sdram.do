# Create the library if it doesnt exist
if {[file exists work]} {
    vdel -lib work -all
}
vlib work

# Compile modules - remember order matters
vlog sdram_controller.v
vlog tb_sdram_controller.v


# Load the simulation (voptargs=+acc is crucial for seeing internal signals for debugging)
vsim -voptargs=+acc work.tb_sdram_controller

# Add the waves
add wave -noupdate -divider "SYSTEM"
add wave -noupdate -radix binary        /tb_sdram_controller/clk
add wave -noupdate -radix binary        /tb_sdram_controller/dut/rst_n
add wave -noupdate -radix unsigned      /tb_sdram_controller/dut/state
add wave -noupdate -radix unsigned      /tb_sdram_controller/dut/sm_count
add wave -noupdate -radix binary        /tb_sdram_controller/ready

add wave -noupdate -divider "HOST INTERFACE"
add wave -noupdate -radix binary        /tb_sdram_controller/wr_request
add wave -noupdate -radix binary        /tb_sdram_controller/rd_request
add wave -noupdate -radix hex           /tb_sdram_controller/addr
add wave -noupdate -radix hex           /tb_sdram_controller/data_in
add wave -noupdate -radix hex           /tb_sdram_controller/data_out

add wave -noupdate -divider "SDRAM COMMANDS"
add wave -noupdate -radix binary        /tb_sdram_controller/CLK_SDRAM
add wave -noupdate -radix binary        /tb_sdram_controller/CKE
add wave -noupdate -radix binary        /tb_sdram_controller/CS_n
add wave -noupdate -radix binary        /tb_sdram_controller/RAS_n
add wave -noupdate -radix binary        /tb_sdram_controller/CAS_n
add wave -noupdate -radix binary        /tb_sdram_controller/WE_n
add wave -noupdate -radix unsigned      /tb_sdram_controller/BA
add wave -noupdate -radix hex           /tb_sdram_controller/A
add wave -noupdate -radix binary        /tb_sdram_controller/UDQM
add wave -noupdate -radix binary        /tb_sdram_controller/LDQM

add wave -noupdate -divider "DATA BUS"
add wave -noupdate -radix hex           /tb_sdram_controller/DQ
add wave -noupdate -radix binary        /tb_sdram_controller/dut/dq_wr
add wave -noupdate -radix binary        /tb_sdram_controller/dq_en

add wave -noupdate -divider "REFRESH"
add wave -noupdate -radix unsigned      /tb_sdram_controller/dut/refresh_count
add wave -noupdate -radix binary        /tb_sdram_controller/dut/refresh_req

# Configure the Wave window
configure wave -signalnamewidth 1
configure wave -namecolwidth 150
configure wave -valuecolwidth 75

onbreak {
    wave zoom full
}

# Run the simulation
run -all

# Set zoom to include full simulation
wave zoom full
