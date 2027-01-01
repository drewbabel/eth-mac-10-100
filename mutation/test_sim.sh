exec 2>&1
set -e
trap "exit 0" EXIT
echo "1 ERROR" > output.txt
unset PYTHONEXECUTABLE
mod=$1 tb=$2
shift 2
ln -sfn $PRJDIR/tb tb
bash $SCRIPTS/create_mutated.sh -o mutated.il

export="read_rtlil mutated.il; chformal -remove; delete t:\$any* t:\$all* t:\$ff; delete -port A:top/o:f_*;"
if [ $# -eq 0 ]; then
  yosys -ql export.log -p "$export rename -top $mod; write_verilog -noattr mutated.v"
elif [ $mod = eth_mac ]; then
  yosys -ql export.log -p "$export rename -top $mod; write_verilog -noattr netlist.v"
  sed "s/^module $mod(/module $mod #(parameter ${*// /, }) (/" netlist.v > mutated.v
else
  yosys -ql export.log -p "$export flatten; rename -top ${mod}_mutated; write_verilog -noattr mutated.v"
  match=$(printf ' && %s' "${@/=/ == }")
  pass=$(printf ', .%s' "${@/=*/}" | sed -E 's/\.([A-Z_]+)/.\1(\1)/g')
  {
    sed -E "s/^module $mod( |$)/module ${mod}_original\1/" $PRJDIR/rtl/$mod.sv
    echo '`default_nettype none'
    sed -nE "/^module $mod( |$)/,/^\);/p" $PRJDIR/rtl/$mod.sv
    echo "if (${match# && }) begin : g_mutated ${mod}_mutated u (.*); end"
    echo "else begin : g_original ${mod}_original #(${pass#, }) u (.*); end"
    echo "endmodule"
  } > wrapper.sv
fi

files=mutated.v
[ ! -f wrapper.sv ] || files="mutated.v wrapper.sv"
if ! iverilog -g2012 -s $tb -y $PRJDIR/rtl -y $PRJDIR/include -y $PRJDIR/tb -Y .sv -o sim $files tb/$tb.sv; then
  result=ERROR
elif [ -f wrapper.sv ] && ! grep -q g_mutated sim; then
  result=ERROR
elif vvp -n sim +max_errors=1 -none > sim.log 2>&1; then
  result=PASS
elif grep -q '^FATAL: ' sim.log; then
  result=FAIL
else
  result=ERROR
fi
echo "1 $result" > output.txt
