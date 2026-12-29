exec 2>&1
set -e
trap "exit 0" EXIT
echo "1 ERROR" > output.txt
unset PYTHONEXECUTABLE
bash $SCRIPTS/create_mutated.sh -o mutated.il
sed "/connect .EN 1'x/s/x/1/" mutated.il > fixed.il && mv fixed.il mutated.il
prepare="chformal -remove; delete t:\$any* t:\$all* t:\$ff; delete -port A:top/o:f_*"
cut=$(printf '%s\n' "$@" | sed -n 's/^cut //p')
if [ -n "$cut" ]; then
  prepare="$prepare; setattr -mod -set blackbox 1 A:hdlname=$cut; flatten -separator _; opt_clean; expose -evert -sep _ t:*$cut"
else
  prepare="$prepare; flatten; opt_clean"
fi
yosys -ql miter.log -p "
  read_rtlil $PRJDIR/database/design.il; $prepare; rename -top original; design -stash original
  read_rtlil mutated.il; $prepare; rename -top mutated; design -stash mutated
  design -copy-from original -as original original
  design -copy-from mutated -as mutated mutated
  miter -equiv -make_outputs -flatten original mutated miter
  hierarchy -top miter; write_rtlil miter.il"

ports() { sed -nE "s/^  wire (width [0-9]+ )?$1 [0-9]+ .($2)$/\2 \1/p" miter.il; }
declare_ports() {
  ports "$1" "$2" | while read -r name _ width; do echo "  $3 [${width:-1}-1:0] $name;"; done
}
clocks=$(ports input 'in_[a-z_]*clk' | cut -d' ' -f1)
resets=$(ports input 'in_[a-z_]*rst_n' | cut -d' ' -f1)
outputs=$(ports output 'gold_[a-z_0-9]*' | cut -d' ' -f1 | sed 's/^gold_//')
{
  echo 'module equiv ((* gclk *) input wire step);'
  echo '  logic [3:0] step_cnt = 0;'
  echo '  logic phase = 0;'
  echo '  always @(posedge step) phase <= !phase;'
  echo '  logic same;'
  echo '  always @(posedge step) if (step_cnt < 8) step_cnt <= step_cnt + 1;'
  declare_ports input 'in_[a-z_0-9]*' '(* anyseq *) logic'
  declare_ports output 'g[a-z]*_[a-z_0-9]*' 'logic'
  echo '  miter u_miter (.*, .trigger());'
  echo '  always @* begin'
  echo '    same = 1;'
  for name in $outputs; do
    valid=$(printf '%s\n' "$@" | sed -n "s/^$name when //p")
    echo "    if ((${valid:-1}) && gold_$name != gate_$name) same = 0;"
  done
  if [ $(echo $clocks | wc -w) -eq 1 ]; then echo "    assume ($clocks == phase);"; fi
  echo '    if (step_cnt < 8) begin'
  for port in $clocks; do echo "      assume ($port == phase);"; done
  for port in $resets; do echo "      assume (!$port);"; done
  if [ $(echo $clocks | wc -w) -eq 1 ]; then
    echo '    end else if (!phase) assert (same);'
  else
    echo '    end else assert (same);'
  fi
  echo '  end'
  if [ $(echo $clocks | wc -w) -eq 1 ]; then
    declare_ports input 'in_[a-z_0-9]*' 'logic' | grep -vE " ($clocks);" | sed -E \
      's/^  logic (.*) (in_.*);/  logic \1 last_\2; always @(posedge step) last_\2 <= \2; always @* if (!phase) assume (\2 == last_\2);/'
  fi
  printf '%s\n' "$@" | sed -nE \
    -e 's/^assume (.*)/  always @* assume (\1);/p' \
    -e 's/^hold (.*) while (.*)/  logic held = 0; logic [63:0] last; \
  always @(posedge step) begin held <= \2; last <= \1; end \
  always @* if (held) assume (last == \1);/p'
  echo 'endmodule'
} > equiv.sv

prepare="read_rtlil miter.il; hierarchy -top equiv; proc; flatten; setundef -undriven -anyseq
  prep -nordff; memory_map; setundef -init -zero; opt_clean"
aiger="opt_clean; simplemap; techmap; setundef -zero; dffunmap; aigmap; opt_clean
  write_aiger -I -B -zinit -no-startoffset equiv.aig"
one_clock="select -set registers t:\$*ff* t:\$*latch* %u
  select -assert-none @registers w:step %co1:+[CLK] r:CLK_POLARITY>0 %i %d; async2sync"
sed -E "s/^  \(.*\) logic \[1-1:0\] ($clocks);/  wire \1 = step;/; /($clocks) == phase/d; / last_in_/d" equiv.sv |
  sed -e 's/(\* gclk \*) //' -e 's/if (!phase) assert/assert/' > one_clock.sv
if [ $(echo $clocks | wc -w) -ne 1 ] ||
  ! yosys -ql equiv.log -p "read -formal one_clock.sv; $prepare; $one_clock; $aiger"; then
  yosys -ql equiv.log -p "read -formal equiv.sv; $prepare; clk2fflogic; formalff -ff2anyinit; $aiger"
fi

prove() {
  yosys-abc -c "read_aiger equiv.aig; fold; strash; scorr; pdr -T 10; iprove -C 1000" > abc.log || { echo ERROR && return; }
  grep -qE '^(Property proved|UNSATISFIABLE)' abc.log && echo PASS && return
  grep -q 'was asserted in frame' abc.log && echo FAIL && return
  yosys-abc -c "read_aiger equiv.aig; fold; strash; scorr; dc2; scorr -F 4; write_aiger small.aig" > small.log || { echo ERROR && return; }
  for options in "--ic3-ctg-max 5 --ic3-ctg-limit 15" "--ic3-dynamic"; do
    perl -e 'alarm 60; exec @ARGV' rIC3 -e ic3 --ic3-drop-po=false $options small.aig > ric3.log && status=0 || status=$?
    grep -q '^UNSAT' ric3.log && echo PASS && return
    grep -q '^SAT' ric3.log && echo FAIL && return
    [ $status -eq 142 ] || { echo ERROR && return; }
  done
  echo UNKNOWN
}
result=$(prove)
echo "1 $result" > output.txt
