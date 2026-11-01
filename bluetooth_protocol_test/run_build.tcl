# Run from any working directory: gw_sh.exe run_build.tcl [syn|pnr]
set here [file dirname [info script]]
cd $here
set stage pnr
if {[llength $argv]>0} { set stage [lindex $argv 0] }
if {$stage ne "syn" && $stage ne "pnr"} { error "expected syn or pnr" }
create_project -name bt_protocol_test -dir "$here/build/gowin" -pn GW5AST-LV138PG484AC1/I0 -device_version B -force
set_option -top_module bt_protocol_test_top
set_option -verilog_std v2001
set_option -global_freq 50
set_option -print_all_synthesis_warning 1
add_file "$here/src/bt_protocol_test_top.v"
add_file "$here/src/bt_cmd_apply.v"
add_file "$here/src/bt_cmd_parse.v"
add_file "$here/src/bt_key_table.v"
add_file "$here/src/bt_line_buf.v"
add_file "$here/src/bt_note_monitor.v"
add_file "$here/src/bt_song_info.v"
add_file "$here/src/bt_song_ram.v"
add_file "$here/src/bt_song_writer.v"
add_file "$here/src/bt_status_snapshot.v"
add_file "$here/src/bt_top.v"
add_file "$here/src/bt_tx_arb.v"
add_file "$here/src/bt_up_arb.v"
add_file "$here/src/bt_uplink_fmt.v"
add_file "$here/src/note_map.v"
add_file "$here/src/sequencer_core.v"
add_file "$here/src/song_rom.v"
add_file "$here/src/status_rgb.v"
add_file "$here/src/uart_rx.v"
add_file "$here/src/uart_tx.v"
add_file "$here/constraints/bt_protocol_test.cst"
add_file "$here/constraints/bt_protocol_test.sdc"
run syn
if {$stage eq "pnr"} { run pnr }
run close
exit
