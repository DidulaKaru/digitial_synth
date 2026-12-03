create_project -in_memory -part xc7a100tcsg324-1
add_files [glob ./rtl/*.v]
add_files -fileset constrs_1 ./constraints/Nexys-A7-100T-Master.xdc
set_property top top_nexys_a7 [current_fileset]
synth_design -top top_nexys_a7 -part xc7a100tcsg324-1
opt_design
place_design
route_design
report_timing_summary -file ./build/timing.rpt
write_bitstream -force ./build/top_nexys_a7.bit
