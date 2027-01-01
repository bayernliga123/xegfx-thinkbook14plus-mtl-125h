#!/bin/bash
# The interrupt delay that XeGfx asks for while an engine works: the decision, the hand-over between threads, and where it is called
set -e; cd "$(dirname "$0")/.."; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cc -std=c11 -Wall -Wextra -Werror -Ishim/include -o "$T/t" tools/test_xg_cpulat.c && "$T/t"
body() { sed -n "/^$2(/,/^}/p; /^static.* $2(/,/^}/p; /^void $2(/,/^}/p" "$1"; }
ck() { if [ "$(body "$1" "$2" | grep -c "$3")" = "$4" ]; then echo "PASS $5"; else echo "FAIL $5"; exit 1; fi; }
I=xkpi/src/i915
# a heartbeat can stop and start while the engine is awake, so only the two ends of the wakeref count
ck $I/intel_engine_pm.c __engine_unpark xg_cpulat_unpark 1 "asked for when the engine wakes"
ck $I/intel_engine_pm.c __engine_park xg_cpulat_park 1 "given back when the engine is idle"
body $I/intel_engine_pm.c __engine_park | awk '/return -EBUSY/{e=NR} /xg_cpulat_park/{p=NR} END{exit !(e && p > e)}' && echo "PASS an engine that is still busy keeps it"
! grep -q xg_cpulat $I/intel_engine_heartbeat.c && echo "PASS the heartbeat does not touch it"
ck $I/xg_i915_cpulat.c xg_cpulat_unpark "counted(engine) &&" 1 "a video or copy engine that wakes asks for nothing"
ck $I/xg_i915_cpulat.c xg_cpulat_park "counted(engine) &&" 1 "nor does it give anything back"
ck $I/xg_i915_cpulat.c counted "RENDER_CLASS || engine->class == COMPUTE_CLASS" 1 "render and compute engines count"
ck $I/xg_i915_cpulat.c xg_cpulat_stop cancel_delayed_work_sync 1 "stop leaves no work behind"
ck shim/src/xnu/xg_kext.cpp xegfx_cpu_lat_sysctl "gStage < 4" 1 "the switch waits for stage 4"
ck $I/xg_i915_exec.c xg_i915_pm_suspend "xg_i915_wa_stop(to_gt(i915))" 1 "sleep stops the workaround check"
ck $I/xg_i915_exec.c xg_i915_pm_resume "xg_i915_wa_start(to_gt(i915))" 1 "wake starts it again"
