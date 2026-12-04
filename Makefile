RTL_SRCS := $(wildcard rtl/*.v)
TB ?= tb_top_nexys_a7
BUILD_DIR := build

.PHONY: sim test wave bit clean

sim:
	mkdir -p $(BUILD_DIR)
	iverilog -Wall -g2005 -I rtl -o $(BUILD_DIR)/$(TB).vvp $(RTL_SRCS) tb/$(TB).v
	vvp $(BUILD_DIR)/$(TB).vvp

# Run every testbench in tb/ (regression)
test:
	bash scripts/run_tests.sh

wave: sim
	gtkwave $(BUILD_DIR)/$(TB).vcd &

bit:
	mkdir -p $(BUILD_DIR)
	vivado -mode batch -nojournal -nolog -source scripts/build.tcl

clean:
	rm -rf $(BUILD_DIR)/*
