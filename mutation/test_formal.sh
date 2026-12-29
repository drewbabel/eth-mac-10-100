exec 2>&1
set -e
trap "exit 0" EXIT
echo "1 ERROR" > output.txt
unset PYTHONEXECUTABLE
mod=$1
shift
status=NONE
bash $SCRIPTS/create_mutated.sh -o mutated.il
yosys -ql rename.log -p "read_rtlil mutated.il; rename -top $mod; write_rtlil $mod.il"

for task in "$@"; do
  sby --dumpcfg $PRJDIR/formal/$mod.sby $task | awk -v il=$mod.il '
    /^\[/ {
      section = $0; print
      if (section == "[files]") print il
      if (section == "[options]") print "timeout 60"
      next
    }
    section == "[files]" || /^timeout/ {next}
    section == "[script]" && /^prep / {print "read_rtlil " il; body = 1}
    section != "[script]" || body' > $task.sby
  sby -f $task.sby || true
  status=$(cut -d' ' -f1 $task/status)
  if grep -q 'opposite polarity' $task/logfile.txt; then status=UNKNOWN; fi
  case $status in FAIL | ERROR) break ;; esac
done
echo "1 $status" > output.txt
