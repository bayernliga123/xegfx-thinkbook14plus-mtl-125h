#!/bin/bash
# i915 asks runtime power management before it makes the GuC forget old GGTT addresses. Whatever FreeBSD's header answers, every
# GGTT update must send one invalidation to each GT. With the header of FreeBSD 2ff9182d none was sent (issue 42).
#   bash tools/test_xg_runtime_pm.sh [source tree]   (default: this one; 0.0.72 and older must fail)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; ROOT="$(cd "${1:-$HERE/..}" && pwd)"
SRC="$HOME/src/xe-src"; I915="$SRC/drm-kmod/drivers/gpu/drm/i915"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT; mkdir -p "$T/next/linux"
sed -n '/^static intel_wakeref_t __intel_runtime_pm_get_if_active(/,/^}$/p' "$I915/intel_runtime_pm.c" > "$T/rpm.inc"
sed -n '/^static void guc_ggtt_ct_invalidate(/,/^}$/p' "$I915/gt/intel_ggtt.c" > "$T/ggtt.inc"
[ -s "$T/rpm.inc" ] && [ -s "$T/ggtt.inc" ]
cat > "$T/t.c" <<'C'
#include <stdbool.h>
#include <stdio.h>
#include <linux/pm_runtime.h>
typedef void *intel_wakeref_t;
struct intel_runtime_pm { struct device *kdev; };
struct intel_uncore { struct intel_runtime_pm *rpm; };
struct intel_gt { struct intel_uncore *uncore; };
#define IS_ENABLED(x) x
static int sent;
static void intel_runtime_pm_acquire(struct intel_runtime_pm *rpm, bool w) { (void)rpm; (void)w; }
static intel_wakeref_t track_intel_runtime_pm_wakeref(struct intel_runtime_pm *rpm) { return rpm; }
#include "rpm.inc"
#define with_intel_runtime_pm_if_active(rpm, wf) for ((wf) = __intel_runtime_pm_get_if_active(rpm, true); (wf); (wf) = NULL)
#define gt_to_guc(gt) (gt)
#define intel_guc_invalidate_tlb_guc(guc) ((void)(guc), sent++)
#include "ggtt.inc"
int main(int c, char **v) {
	struct intel_runtime_pm rpm = { 0 }; struct intel_uncore u = { &rpm }; struct intel_gt gt[2] = { { &u }, { &u } };
	for (int bind = 0; bind < 10; bind++) for (int i = 0; i < 2; i++) guc_ggtt_ct_invalidate(&gt[i]);
	int in_use = __intel_runtime_pm_get_if_active(&rpm, false) != NULL, ok = sent == 20 && in_use;
	printf("%s %s: 10 GGTT updates on 2 GTs sent %d invalidations, \"in use\" is %d\n", ok ? "ok  " : "FAIL", c > 1 ? v[1] : "", sent, in_use);
	return !ok;
}
C
try() { # <name> <include directory that holds FreeBSD's answer>
	xcrun clang -Wall -Wextra -Wno-unused-function -DCONFIG_PM=1 -D_KERNEL_STUB -I "$T" -I "$ROOT/shim/include" -I "$2" "$T/t.c" -o "$T/t" && "$T/t" "$1"
}
bad=0
for a in 1 -22; do
	printf '#include <stddef.h>\nstruct device;\nstatic inline int pm_runtime_get_if_active(struct device *d) { (void)d; return (%s); }\nstatic inline int pm_runtime_get_if_in_use(struct device *d) { (void)d; return (%s); }\n' "$a" "$a" > "$T/next/linux/pm_runtime.h"
	try "FreeBSD's header answers $a" "$T/next" || bad=1
done
[ $bad = 0 ] && echo "ALL OK" || { echo "NOT OK"; exit 1; }
