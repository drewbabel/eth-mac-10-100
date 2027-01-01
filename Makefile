#   make MOD=<module>           		compile rtl/ + that tb, run (test FAIL exits nonzero)
#   make MOD=<module> MAX_ERRORS=<n>	stop after n mismatches
#   make MOD=<module> SEED=<n>   		run with random seed n (default 1)
#   make MOD=<module> WAVES=0   		run without writing tb.vcd
#   make MOD=eth_mac SRAM=1       		run with the compiled memory macro model
#   make MOD=eth_mac HCLK_HALF=<n>	HCLK of 250/n MHz, n from 2 to 108
#   make wave MOD=<module>        		same, then open the waveform in surfer (opens even on FAIL)
#   make view MOD=<module>         		open testbench waveform in surfer (error if .vcd missing)
#   make formal MOD=<module>  		    run every SymbiYosys task in formal/$(MOD).sby (FAIL exits nonzero)
#   make formal wave MOD=<module>  		run the proof, then open the waveform if it fails
#   make formal view MOD=<module>  		open the last proof waveform
#   make mutate MOD=<module>  		    run the testbench and proof on 100 mutations
#   make mutate MOD=<module> SIZE=<n>	same on n mutations, SIZE=all for every one
#   make coverage MOD=<module>    		run in Verilator from random start values, print coverage
#   make peer                   		run cocotbext-eth and LiteEth against the whole MAC
#   make trace MOD=<module>    		    print a formal counterexample as text
#   make clean                  		delete build artifacts (build/, *.vcd)

RTL := $(wildcard rtl/*.sv)
TB  := $(firstword $(wildcard tb/$(MOD)_tb.sv))
CHECKERS := $(wildcard include/*_checker.sv)
MACRO := $(if $(SRAM)$(filter sram_512x33_2p,$(MOD)),include/sram_512x33_2p.sv)
SIM := build/sim
WAVE_STATE := tb/$(MOD).ron
REF := $(wildcard tb/$(MOD)_ref.py)
SEED ?= 1
export SEED
FORMAL := formal/$(MOD).sby
OPEN_FORMAL := $(and $(filter formal,$(MAKECMDGOALS)),$(filter wave view,$(MAKECMDGOALS)))

run:
	@test -n "$(MOD)" || { echo "usage: make MOD=<module>"; exit 1; }
	@mkdir -p build
	$(if $(REF),python3 $(REF))
	iverilog -g2012 -s $(MOD)_tb -o $(SIM) $(if $(SRAM),-DETH_MAC_SRAM) $(MACRO) $(RTL) $(CHECKERS) $(TB)
	vvp $(SIM) $(if $(filter 0,$(WAVES)),-none) +seed=$(SEED) $(if $(MAX_ERRORS),+max_errors=$(MAX_ERRORS)) $(if $(HCLK_HALF),+hclk_half=$(HCLK_HALF))

peer:
	python3 tb/peer/run.py --speed 100
	python3 tb/peer/run.py --speed 10

COVERAGE := build/coverage/$(MOD)
START ?= 1

coverage:
	@test -n "$(MOD)" || { echo "usage: make coverage MOD=<module>"; exit 1; }
	@mkdir -p $(COVERAGE)
	$(if $(REF),python3 $(REF))
	@printf '`verilator_config\ncoverage_off -file "tb/*"\ncoverage_off -file "include/*"\n' > $(COVERAGE)/bench.vlt
	verilator --binary --timing --coverage -Wno-fatal -Wno-lint -Wno-TIMESCALEMOD --quiet \
	  --x-assign unique --x-initial unique -Mdir $(COVERAGE)/obj -o sim \
	  --top-module $(MOD)_tb -y rtl -y include -y tb $(COVERAGE)/bench.vlt $(TB)
	$(COVERAGE)/obj/sim +verilator+rand+reset+2 +verilator+seed+$(START) +seed=$(SEED) \
	  +verilator+coverage+file+$(COVERAGE)/coverage.dat
	verilator_coverage --annotate $(COVERAGE)/annotated --annotate-min 1 \
	  $(COVERAGE)/coverage.dat

ifneq ($(OPEN_FORMAL),)
formal:
	@:

pick_trace = awk '/summary: engine_/ {cut = /did not return/} \
	  /summary: .*trace.*: / && !cut {rank = /induction/ ? 1 : 0; if (!n++ || rank < best) {best = rank; vcd = $$NF}} \
	  END {print vcd}' $$dir/logfile.txt

# Replay at abc depth
replay_sby = n=$$(sed -n 's/.*asserted in frame \([0-9]*\).*/\1/p' $$dir/logfile.txt | sort -n | head -1); \
	  awk -v n=$$(($${n:-37} + 3)) '/depth [0-9]+$$/ {next} \
	  {sub(/abc .*/, "smtbmc bitwuzla"); sub(/mode prove/, "mode bmc"); print} \
	  /^\[options\]/ {print "depth " n}' $(FORMAL)

use_replay = if grep -qs FAIL $$dir/replay/status; then dir=$$dir/replay; fi

open_vcd = echo "surfer $$vcd"; surfer $$vcd &

show_fail = awk -v vcd="$$vcd" '/Unreached cover statement at/ {sub(/.*Unreached/, "unreached"); print} \
	  /summary: .*trace.*: / {other = vcd != "" && $$NF != vcd} \
	  /summary:   failed assertion/ && !other {sub(/.*summary: +/, ""); print}' $$dir/logfile.txt | sort -u

wave:
	@test -n "$(MOD)" || { echo "usage: make formal wave MOD=<module>"; exit 1; }
	@tasks=$$(sby --dumptasks $(FORMAL)); \
	for t in $${tasks:-all}; do \
	  if [ $$t = all ]; then dir=formal/$(MOD); arg=; else dir=formal/$(MOD)_$$t; arg=$$t; fi; \
	  echo "== $(MOD): $$t =="; \
	  if ! sby -f $(FORMAL) $$arg; then \
	    if grep -q '(abc .*) returned FAIL' $$dir/logfile.txt && ! $(pick_trace) | grep -q 'trace\.vcd'; then \
	      echo; echo "abc left no waveform, replaying the failure with smtbmc"; \
	      $(replay_sby) | sby -f -d $$dir/replay $${arg:+-T $$arg}; \
	    fi; \
	    $(use_replay); \
	    vcd=$$($(pick_trace)); \
	    echo; echo "FAILED: $(MOD) $$t"; \
	    $(show_fail); \
	    test -f "$$vcd" || { echo "No waveform for this failure"; exit 1; }; \
	    $(open_vcd) \
	    exit 1; \
	  fi; \
	done; echo "PASS: $(MOD), no failure to open"

view:
	@dir=$$($(pick_run)); test -n "$$dir" || exit 1; \
	$(use_replay); \
	vcd=$$($(pick_trace)); \
	test -f "$$vcd" || { echo "Error: no .vcd found in $$dir/"; exit 1; }; \
	$(open_vcd)
else
wave:
	@test -n "$(MOD)" || { echo "usage: make wave MOD=<module>"; exit 1; }
	@mkdir -p build
	$(if $(REF),python3 $(REF))
	iverilog -g2012 -s $(MOD)_tb -o $(SIM) $(if $(SRAM),-DETH_MAC_SRAM) $(MACRO) $(RTL) $(CHECKERS) $(TB)
	-vvp $(SIM) +seed=$(SEED) $(if $(MAX_ERRORS),+max_errors=$(MAX_ERRORS))
	surfer $$(ls *.vcd 2>/dev/null | head -1) $$(test -f $(WAVE_STATE) && echo "-s $(WAVE_STATE)") &

view:
	@test -n "$(MOD)" || { echo "usage: make view MOD=<module>"; exit 1; }
	@test -f "tb/$(MOD).ron" || { echo "Error: tb/$(MOD).ron not found"; exit 1; }
	@test -f tb.vcd || { echo "Error: no tb.vcd, run make wave MOD=$(MOD) first"; exit 1; }
	surfer tb.vcd -s $(WAVE_STATE) &
endif

ifeq ($(OPEN_FORMAL),)
formal:
	@test -n "$(MOD)" || { echo "usage: make formal MOD=<module>"; exit 1; }
	@tasks=$$(sby --dumptasks $(FORMAL)); \
	if [ -z "$$tasks" ]; then sby -f $(FORMAL); \
	else for t in $$tasks; do echo "== $(MOD): $$t =="; sby -f $(FORMAL) $$t || exit 1; done; fi
endif

SIZE ?= 100
MUTATE := build/mutation/$(MOD)

mutate:
	@test -f "mutation/$(MOD).mcy" || { echo "usage: make mutate MOD=<module>"; exit 1; }
	@mkdir -p $(MUTATE)
	@ref=tb/$$(grep -o '[a-z_]*_tb' mutation/$(MOD).mcy | sed 's/_tb$$/_ref.py/'); \
	  if [ -f $$ref ]; then python3 $$ref; fi
	@for d in rtl include tb formal mutation; do ln -sfn $(CURDIR)/$$d $(MUTATE)/$$d; done
	@{ cat mutation/$(MOD).mcy mutation/common.mcy; \
	  printf '\n[options]\nsize %s\n' $(SIZE:all=1000000); } > $(MUTATE)/config.mcy
	cd $(MUTATE) && mcy init -f && mcy run $(if $(JOBS),-j $(JOBS))

# Run directory picker
define pick_run
	test -n "$(MOD)" || { echo "usage: make $@ MOD=<module>" >&2; exit 1; }; \
	runs=$$(for d in formal/$(MOD)/ formal/$(MOD)_*/; do [ -f "$$d/status" ] && echo "$${d%/}"; done); \
	[ -n "$$runs" ] || { echo "No runs for $(MOD), try: make formal MOD=$(MOD)" >&2; exit 1; }; \
	if [ $$(echo "$$runs" | wc -l) -eq 1 ]; then echo "$$runs"; else \
	  i=0; for d in $$runs; do i=$$((i+1)); \
	    printf '  %d) %-12s %-6s%s\n' $$i "$$(basename $$d | sed 's/^$(MOD)_//')" \
	      "$$(cut -d' ' -f1 $$d/status)" \
	      "$$(find $$d -name trace.yw 2>/dev/null | head -1 | sed 's/.*/counterexample/')" >&2; \
	  done; \
	  printf 'Select task: ' >&2; read n; \
	  sel=$$(echo "$$runs" | sed -n "$${n}p" 2>/dev/null); \
	  [ -d "$$sel" ] || { echo "No task $$n" >&2; exit 1; }; \
	  echo "$$sel"; fi
endef

trace:
	@dir=$$($(pick_run)); test -n "$$dir" || exit 1; \
	yw=$$(find $$dir -name 'trace.yw' 2>/dev/null | head -1); \
	test -n "$$yw" || { echo "Error: no trace.yw in $$dir/, that run has no counterexample"; exit 1; }; \
	yosys-witness display $$yw | cat

clean:
	rm -rf build *.vcd sim_build results.xml

.DEFAULT_GOAL := run
.PHONY: run peer wave view formal mutate coverage trace clean
