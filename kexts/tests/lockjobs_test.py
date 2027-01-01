#!/usr/bin/env python3
"""lockjobs_test.py [tree] [none|address|thread] [i/n]: CPU locks of a surface against GPU jobs. The real kext routines run on a
model of IOSurface's own lock path, then every case runs again on a broken copy that it has to reject."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

args = sys.argv[1:]
part, of = map(int, args.pop().split('/')) if args and '/' in args[-1][1:] and args[-1][0].isdigit() else (0, 1)   # broken copies i, i + n, ...
san = args.pop() if args and args[-1] in ('none', 'address', 'thread') else 'address'
root = Path(args[0] if args else Path(__file__).resolve().parents[1]).resolve()
acc = root / 'XeGfxAccel/accel'
gl = (acc / 'xeflip_glue.inc').read_text()
nv = (acc / 'nvrm-accel.cpp').read_text()


def cut(source, start, end):
    assert source.count(start) == 1, start
    i = source.index(start)
    return source[i:source.index(end, i)]


parts = {
    'jobs.h': (acc / 'xeflip_lock_jobs.h').read_text(),
    'settings.inc': cut(gl, 'static int gLockWait =', 'SYSCTL_QUAD') + cut(gl, 'static int nvlock_wait_sysctl', 'SYSCTL_PROC'),
    'selector.inc': cut(gl, 'static uint64_t nvXeForeignStaleNs(void)\n', '#endif\n\nstatic inline int xfConsumePairDirtyLocked'),
    'cache.inc': cut(nv, 'static bool nvXeLockCache(uint32_t sid, bool complete, struct XfLockSurf *s)\n', '#endif'),
    'event.inc': cut(nv, 'IOAccelEvent *NVResource::gartEvent()\n', '#endif'),
    'sleep.inc': 'static void sleepMessage(void *me) {\n' + cut(nv, '                __atomic_store_n(&gXeSystemSleeping, 1u', '                return kIOReturnSuccess;')
                 + '}\nstatic void sleepCall() {\n' + cut(nv, '        __atomic_store_n(&gXeSystemSleeping, 1u, __ATOMIC_RELEASE);\n        nvXeLockJobsDrop', '        IOGraphicsAccelerator2::systemWillSleep')
                 .replace('(this,', '(nullptr,') + '}\n',
    'family.inc': cut(nv, 'static bool nvFamLock(NVAccel *a, bool tryOnly)\n', 'enum { kNVSVPend'),
    'callbacks.inc': cut(nv, '    void acceleratorDidLock(', '#endif'),
    'root.inc': cut(nv, 'static void *nvSurfaceRoot(', 'static unsigned gNVSVOk'),
    'period.inc': cut(gl, 'static inline uint32_t nvXeForeignFrameUs(', 'static SInt64 gCntHdmiCopyHoldWaits')
                  + cut(gl, 'static inline uint32_t nvXeForeignWaitMaxUs(', 'static void nvXePublishFramePeriodProperty')
                  + cut(gl, 'static void xfTimingAdd(', 'static uint64_t nvXeFlipBusyNs'),
}

# case that has to notice, original, broken
mutations = [
    ('off', 'static int gLockWait = 0;', 'static int gLockWait = 1;'),
    ('later', 'const uint64_t last = gLockJobs.number;', 'const uint64_t last = ~0ull;'),
    ('write', '(writing || t->use[i].writes)', 't->use[i].writes'),
    ('read', 'nvXeLockWait(_ZNK9IOSurface12getSurfaceIDEv(surf), writing != 0u)', 'nvXeLockWait(_ZNK9IOSurface12getSurfaceIDEv(surf), true)'),
    ('scheduled', 'if (job && k < w) nvXeLockCacheNew(&surf[k]);', ''),
    ('scheduled', 'if (gLockJobs.waiters) IOLockWakeup(l, (event_t)&gLockJobs, false);', ''),
    ('later', 'if (!first) t->number++;', ''),
    ('two', 'while ((i = xfJobsBlocking(&gLockJobs, sid, last, writing, ws)) != 0u && nvXeLockWaitOn()) {',
     'for (bool once = true; (i = xfJobsBlocking(&gLockJobs, sid, last, writing, ws)) != 0u && once && nvXeLockWaitOn(); once = false) {'),
    ('many', '*p = u->next;', '*p = 0;'),
    ('many', 'u->more = t->use[first].more;', ''),
    ('seed', 'nvXeLockCacheNew(&surf[n++]);', 'n++;'),
    ('window', 'if (ws) {   // once', 'if (false) {   // once'),
    ('window', 'while ((i = xfJobsBlocking(&gLockJobs, sid, last, writing, ws)) != 0u) gLockJobs.use[gLockJobs.use[i].first].passed = 1u;', ''),
    ('window', '!(server && t->use[t->use[i].first].passed)', '!(server && t->use[i].passed)'),
    ('destroyed', 'if (reading | writing) nvXeLockWait(', 'if (surf) nvXeLockWait('),
    ('accelerator', '__atomic_load_n(&gAccelLockOwner, __ATOMIC_RELAXED) != current_thread()', 'true'),
    ('exiting', ' || proc_exiting(current_proc())', ''),
    ('limit', 'if (now >= limit) {', 'if (false) {'),
    ('slow', 'const uint32_t lost = xfJobsOverdue(&gLockJobs, i);', 'const uint32_t lost = ++gLockJobs.overdue;'),
    ('giveup', '__atomic_store_n(&gLockWait, 0, __ATOMIC_RELEASE);', ''),
    ('slow', 'if (u->state == XF_JOB_OVERDUE) t->overdue--;', ''),
    ('forgotten', 'nvXeLockJobLost(l, i, nowNs);\n        job =', 'job = job;\n        job ='),
    ('client', '    nvXeLockJobsDrop(clientToken);', ''),
    ('client', '(!owner || t->use[i].owner == owner)', 'true'),
    ('sleep', '                nvXeLockJobsDrop(0ull);', ''),
    ('sleep', '        nvXeLockJobsDrop(0ull);\n        nvXeAccelWillSleep(nullptr', '        nvXeAccelWillSleep(nullptr'),
    ('sleep', ' && !__atomic_load_n(&gXeSystemSleeping, __ATOMIC_ACQUIRE)', ''),
    ('stranger', 't->use[i].owner == owner && t->use[i].life', 't->use[i].life'),
    ('stranger', 't->use[i].life == handle >> 16 &&', ''),
    ('full', 'count > XF_JOBS_SLOTS - t->used', 'false'),
    ('off', 'if (!v) nvXeLockJobsDrop(0ull);', ''),
    ('server', ' || nvXeSelfIsWindowServer()) return 0u;', ') return 0u;'),
    ('third', 'lost >= XF_JOBS_MAX_OVERDUE && i <= t->top', 'false'),
    ('third', 'xfJobsLostBy(t, owner) >= XF_JOBS_MAX_OVERDUE)) return 0u;', 'false)) return 0u;'),
    ('third', 'const bool off = gLockJobs.overdue >= XF_JOBS_GIVE_UP;', 'const bool off = lost >= XF_JOBS_MAX_OVERDUE;'),
    ('forgotten', 'if (nowNs > gLockJobs.use[i].ns + XF_JOBS_DEAD_NS) {', 'if (false) {'),
    ('behind', 't->use[u->first].state != XF_JOB_OVERDUE && ns', 'u->state == XF_JOB_LISTED && ns'),
    ('once', 't->use[u->first].state != XF_JOB_OVERDUE && ns', 'u->state != XF_JOB_OVERDUE && ns'),
    ('once', '(into && (!first || t->use[first].state == XF_JOB_OVERDUE))', '(into && !first)'),
    ('prepare', 'nvXeLockCache(sids[k], false, &surf[n])', 'nvXeLockCache(sids[k], true, &surf[n])'),
    ('meanwhile', 'job = nvXeLockWaitOn() ? xfJobsStart', 'job = true ? xfJobsStart'),
    ('foreign', 'if (k < writes) w = n;', 'w = n;'),
    ('nameless', 'if (count != (a->scalarInput[0] >> 8 & 0xffu)) return kIOReturnBadArgument;', ''),
    ('held', '        if (reading | writing) nvXeLockWait(', '        if (reading | writing) { this->retain(); this->release(); }\n        if (reading | writing) nvXeLockWait('),
    ('gone', '(surf), writing != 0u);\n', '(surf), writing != 0u), cache ? _ZN20IOSurfaceDeviceCache10setCurrentEv(cache) : (void)0;\n'),
    ('first', 'nvXeLockCacheNew(&surf[n++]);', 'nvXeLockCacheNew(&surf[n]), nvXeLockCacheDone(&surf[n]);'),
    ('closed', '    _ZN9IOSurface12clientRetainEv(surf);', '    (void)0;'),
    ('closed', 'if (_ZN9IOSurface13clientReleaseEv(s->surf)) _ZN9IOSurface28prune_orphaned_device_cachesEv(s->surf);', '_ZN9IOSurface13clientReleaseEv(s->surf);'),
]

flags = {'none': [], 'address': ['-fsanitize=address,undefined', '-fno-sanitize-recover=all'], 'thread': ['-fsanitize=thread']}
out = root.parent / 'out'
out.mkdir(exist_ok=True)
with tempfile.TemporaryDirectory(prefix='lockjobs.', dir=out) as tmp:
    env = dict(os.environ, TMPDIR=tmp)

    def build(name, changed={}):
        work = Path(tmp) / name
        work.mkdir()
        for part, text in {**parts, **changed}.items():
            (work / part).write_text(text)
        subprocess.run(['clang++', '-std=c++17', '-O1', '-g', '-Wall', '-Wno-unused', '-Wno-invalid-offsetof', *flags[san],
                        '-I', work, '-I', acc, Path(__file__).with_name('lockjobs_test.cpp'), '-o', work / 't'], check=True, env=env)
        return work / 't'

    if subprocess.run([build('good')]).returncode:
        sys.exit(1)
    for n, (case, old, new) in list(enumerate(mutations))[part::of]:
        hits = [p for p, text in parts.items() if old in text]
        assert len(hits) == 1 and parts[hits[0]].count(old) == 1, (old, hits)
        r = subprocess.run([build(f'm{n}', {hits[0]: parts[hits[0]].replace(old, new)}), case], capture_output=True, text=True)
        if not r.returncode or not ('FAIL ' in r.stdout or 'Sanitizer' in r.stderr or 'runtime error' in r.stderr):
            print(r.stdout, r.stderr, f'NOT NOTICED by {case}: {old!r}')
            sys.exit(1)
        print(f'noticed by {case}: {old[:70]!r}', flush=True)
print(f'{len(mutations[part::of])} of {len(mutations)} broken copies noticed')
