#!/usr/bin/env python3
"""lockwait_test.py <tree> [address|thread]: the kext's own code of selector 4 with real threads and scheduled time; a GPU is a
sleep. How long does a reader wait for the writes of another process? BREAK=1 clears a dead writer's marks at once, BREAK=2 lets
every reader give up like WindowServer, BREAK=3 takes the limit of 2 s away, BREAK=4 waits until nobody writes instead of for
the writes pending at the start, BREAK=5 keeps the task address of a dead writer: the test must fail each time."""
import os, re, subprocess, sys, tempfile
root = os.path.abspath(sys.argv[1]); acc = root + '/XeGfxAccel/accel/'; san = sys.argv[2] if len(sys.argv) > 2 else 'address'; brk = os.environ.get('BREAK', '0')
gl = open(acc + 'xeflip_glue.inc', encoding='utf-8').read()
def cut(s, a, b):
    assert s.count(a) == 1, (s.count(a), a); i = s.index(a); return s[i:s.index(b, i)]
def sub(s, a, b):
    assert s.count(a) >= 1, a; return s.replace(a, b)
sel4 = cut(gl, 'static uint64_t nvXeForeignStaleNs(void)\n', '#endif\n\nstatic inline int xfConsumePairDirtyLocked')
if brk == '1': sel4 = sub(sel4, 'xfForeignOwnerGone(&gForeignTable', 'xfForeignPurgeOwner(&gForeignTable')
if brk == '2': sel4 = sub(sel4, 'const bool patient = !nvXeSelfIsWindowServer();', 'const bool patient = false;')
if brk == '3': sel4 = sub(sel4, 'timeoutNs < waitStartNs + XF_FOREIGN_TICKET_CAP_NS', 'timeoutNs > 0ull')
hdr = open(acc + 'xeflip_foreign_sync.h', encoding='utf-8').read()
if brk == '5': hdr = sub(hdr, 'ow->taskKey = 0ull; /*', '/*')
if brk == '4': hdr = sub(hdr, '(int32_t)(ow->writesDone - tk[k].until) < 0)', 'ow->writeCount > 0u)')
src = r'''
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <mutex>
#include <thread>
#include <map>
#include <functional>
#include <algorithm>
#define NMX_XEGFX 1
typedef int SInt32; typedef long long SInt64; typedef void *event_t; typedef int IOReturn; typedef void *task_t; typedef const void *thread_t;
enum { kIOReturnSuccess = 0, kIOReturnBadArgument = 1, kIOReturnNoMemory = 2, kMicrosecondScale = 1000, THREAD_UNINT = 0 };
struct IOLock { std::mutex m; std::condition_variable c; };
static IOLock *IOLockAlloc() { return new IOLock; } static void IOLockFree(IOLock *l) { delete l; }
static void IOLockLock(IOLock *l) { l->m.lock(); } static void IOLockUnlock(IOLock *l) { l->m.unlock(); } static bool IOLockTryLock(IOLock *l) { return l->m.try_lock(); }
static void IOLockWakeup(IOLock *l, event_t, bool) { l->c.notify_all(); }
// One producer and one reader. Charge only the requested sleep, measuring
// host oversleep alongside each deadline so a stall cannot age a ticket.
static uint64_t nowNs = 1000000000, nextEvent = UINT64_MAX, hostDelay;
static std::mutex schedule;
static std::condition_variable changed;
static uint64_t mach_absolute_time() { return nowNs; }
static void sleepMs(double ms) {
    std::unique_lock<std::mutex> lock(schedule);
    nextEvent = nowNs + (uint64_t)(ms * 1e6);
    changed.notify_one();
    changed.wait(lock, [] { return !nextEvent; });
}
static std::thread producer(std::function<void()> work) {
    nextEvent = 0;
    return std::thread([work] {
        work();
        std::lock_guard<std::mutex> lock(schedule);
        nextEvent = UINT64_MAX;
        changed.notify_one();
    });
}
static const auto reader = std::this_thread::get_id();
static bool advance(uint64_t deadline) {
    std::unique_lock<std::mutex> lock(schedule);
    // A writer can itself yield to the waiting reader for up to 2 ms.
    if (std::this_thread::get_id() == reader)
        changed.wait(lock, [] { return nextEvent != 0; });
    const uint64_t target = nextEvent ? std::min(deadline, nextEvent) : deadline;
    if (target == UINT64_MAX) return false;
    if (target > nowNs) {
        const auto start = std::chrono::steady_clock::now();
        const auto delay = std::chrono::nanoseconds(target - nowNs);
        std::this_thread::sleep_for(delay);
        hostDelay += std::chrono::duration_cast<std::chrono::nanoseconds>(
            std::chrono::steady_clock::now() - start - delay).count();
        nowNs = target;
    }
    if (target == nextEvent) {
        nextEvent = 0;
        changed.notify_one();
        changed.wait(lock, [] { return nextEvent != 0; });
    }
    return true;
}
static void finish(std::thread &t) {
    while (advance(UINT64_MAX)) {}
    t.join();
}
static void absolutetime_to_nanoseconds(uint64_t a, uint64_t *n) { *n = a; }
static void clock_interval_to_deadline(uint32_t i, uint32_t s, uint64_t *d) { *d = mach_absolute_time() + (uint64_t)i * s; }
static void IOLockSleepDeadline(IOLock *l, event_t, uint64_t d, int) {
    IOLockUnlock(l);
    advance(d);
    IOLockLock(l);
}
static bool OSCompareAndSwapPtr(void *a, void *b, void *volatile *p) { return __sync_bool_compare_and_swap(p, a, b); }
static SInt64 OSAddAtomic64(SInt64 v, SInt64 *p) { return __atomic_fetch_add(p, v, __ATOMIC_RELAXED); }
static void OSIncrementAtomic(volatile SInt32 *p) { __atomic_fetch_add(p, 1, __ATOMIC_RELAXED); } static void OSDecrementAtomic(volatile SInt32 *p) { __atomic_fetch_sub(p, 1, __ATOMIC_RELAXED); }
#define ALOG(...) do { } while (0)
#include "xeflip_foreign_sync.h"
struct IOExternalMethodArguments { const uint64_t *scalarInput; uint32_t scalarInputCount; uint64_t *scalarOutput; uint32_t scalarOutputCount; };
static int gForeignSurfOn = 1, gForeignSurfStaleMs = 200; static uint32_t gXfSleeping, gDisplayModeEpoch; static int gDisplayModeChanging;
static volatile uint32_t gForeignSurfActive; static XfForeignSurfTable gForeignTable; static IOLock *gForeignSurfLock = new IOLock;
static SInt64 gCntForeignSurfMarks, gCntForeignSurfWaits, gCntForeignSurfWaitUs, gCntForeignSurfTimeouts, gCntForeignSurfExpired, gCntForeignSurfCapDrop, gCntForeignSurfDeadlocks;
static IOLock *xfForeignLock() { return gForeignSurfLock; }
static uint32_t nvXeForeignFrameUs(const uint32_t *, uint32_t) { return 11111u; } static uint32_t nvXeForeignWaitMaxUs(uint32_t f) { return xfForeignWaitEffUsEx(0, f, 0u); }
static uint64_t nvXeUs(uint64_t t0) { return (mach_absolute_time() - t0) / 1000u; } static void nvXeGtOnForeignWait(int) { }
static bool nvrm_uid_privileged(uint32_t) { return false; } static uint32_t kauth_getuid() { return 501; }
static thread_local const char *self = "reader"; static void proc_selfname(char *b, int n) { snprintf(b, (size_t)n, "%s", self); }
''' + sel4 + r'''
static uint32_t ctlT(uint32_t op, uint32_t sid, uint64_t token, uint64_t task) { uint64_t in[2] = { op | 1u << 8, sid }, out = 99; IOExternalMethodArguments a = { in, 2, &out, 1 }; return nvXeForeignSurfCtl(&a, token, task) ? 98u : (uint32_t)out; }
static uint32_t ctl(uint32_t op, uint32_t sid, uint64_t token) { return ctlT(op, sid, token, token); }
static int failed; static void check(bool ok, const char *what, double got, double lo, double hi) { ok = ok && got >= lo && got <= hi; printf("%s %s: %.1f ms (allowed %.0f to %.0f)\n", ok ? "PASS" : "FAIL", what, got, lo, hi); if (!ok) failed++; }
struct Timer { uint64_t t = mach_absolute_time(); double ms() { return (double)(mach_absolute_time() - t) / 1e6; } };
static std::thread gpu(uint32_t sid, uint64_t token, double ms) { return producer([=] { sleepMs(ms); ctl(XF_FOREIGN_OP_MARK_READY, sid, token); }); }
int main() { setvbuf(stdout, nullptr, _IONBF, 0); const double S = SLACK; xfForeignInit(&gForeignTable);
  for (double g : { 5., 25., 60., 120. }) { ctl(XF_FOREIGN_OP_MARK_PENDING, 1, 7); std::thread t = gpu(1, 7, g); Timer c; const uint32_t st = ctl(XF_FOREIGN_OP_WAIT_READY, 1, 8); char w[80]; snprintf(w, sizeof w, "reader in another process, GPU work of %.0f ms, status %u", g, st); check(st == 0, w, c.ms(), g - 1, g + S); finish(t); }
  { ctl(XF_FOREIGN_OP_MARK_PENDING, 1, 7); std::thread t = gpu(1, 7, 25); self = "WindowServer"; Timer c; const uint32_t st = ctl(XF_FOREIGN_OP_WAIT_READY, 1, 8); self = "reader"; check(st == 1, "WindowServer gives up after 0.85 of a refresh", c.ms(), 9, 9.5 + S); finish(t); }
  { ctl(XF_FOREIGN_OP_MARK_PENDING, 2, 7); nvXeForeignSurfClientClose(7); Timer c; ctl(XF_FOREIGN_OP_WAIT_READY, 2, 8); check(true, "writer has exited, its mark ends by age", c.ms(), 150, 215 + S); if (gForeignTable.activeTotal) { printf("FAIL marks left\n"); failed++; } }
  { ctl(XF_FOREIGN_OP_WAIT_AND_MARK | XF_FOREIGN_FLAG_READ_ONLY, 2, 7); nvXeForeignSurfClientClose(7); if (gForeignTable.activeTotal) { printf("FAIL a dead reader still holds\n"); failed++; } }
  // a surface that is never without a pending write: two frames of 20 ms overlap
  { std::atomic<bool> stop{false}; ctl(XF_FOREIGN_OP_MARK_PENDING, 3, 7); std::thread t = producer([&] { while (!stop) { sleepMs(10); ctl(XF_FOREIGN_OP_MARK_PENDING, 3, 7); sleepMs(10); ctl(XF_FOREIGN_OP_MARK_READY, 3, 7); } ctl(XF_FOREIGN_OP_MARK_READY, 3, 7); });
    const auto start = nowNs + 35000000; while (nowNs < start) advance(start); Timer c; const uint32_t st = ctl(XF_FOREIGN_OP_WAIT_READY, 3, 8); check(st == 0, "reader of a surface that is drawn without a pause", c.ms(), 0, 45 + S); stop = true; finish(t); }
  { std::atomic<bool> stop{false}; ctl(XF_FOREIGN_OP_MARK_PENDING, 6, 7); std::thread t = producer([&] { while (!stop) { sleepMs(50); ctl(XF_FOREIGN_OP_MARK_PENDING, 6, 7); } }); Timer c; ctl(XF_FOREIGN_OP_WAIT_READY, 6, 8); check(true, "the GPU hangs and the writer goes on committing", c.ms(), 900, 1030 + S); stop = true; finish(t); xfForeignPurgeOwner(&gForeignTable, 7); }
  { for (int i = 0; i < 40; i++) ctl(XF_FOREIGN_OP_MARK_PENDING, 7, 7); std::atomic<bool> stop{false}; std::thread t = producer([&] { while (!stop) { sleepMs(100); ctl(XF_FOREIGN_OP_MARK_READY, 7, 7); ctl(XF_FOREIGN_OP_MARK_PENDING, 7, 7); } });
    Timer c; const uint32_t st = ctl(XF_FOREIGN_OP_WAIT_READY, 7, 8); check(st == 1, "a writer 4 s behind that goes on: the reader takes the picture as it is", c.ms(), 1950, 2050 + S); stop = true; finish(t); xfForeignPurgeOwner(&gForeignTable, 7); }
  { ctl(XF_FOREIGN_OP_MARK_PENDING, 9, 7); nvXeForeignSurfClientClose(7); Timer c; ctlT(XF_FOREIGN_OP_WAIT_READY, 9, 10, 7); check(true, "the writer has exited, the reader's task has its address", c.ms(), 150, 215 + S); }
  { ctl(XF_FOREIGN_OP_MARK_PENDING, 11, 7); std::thread t = producer([] { sleepMs(20); __atomic_store_n(&gXfSleeping, 1u, __ATOMIC_RELEASE); IOLockLock(gForeignSurfLock); IOLockWakeup(gForeignSurfLock, &gForeignTable, false); IOLockUnlock(gForeignSurfLock); }); Timer c; ctl(XF_FOREIGN_OP_WAIT_READY, 11, 8); check(true, "the machine goes to sleep", c.ms(), 15, 22 + S); finish(t); gXfSleeping = 0; xfForeignPurgeOwner(&gForeignTable, 7); }
  if (gForeignTable.activeWaiters || gForeignTable.ticketWaiters || gForeignTable.activeTotal) { printf("FAIL left over: %u %u %u\n", gForeignTable.activeWaiters, gForeignTable.ticketWaiters, gForeignTable.activeTotal); failed++; }
  printf("Host sleep overrun %.1f ms\n", hostDelay / 1e6); printf("%d failed\n", failed); return failed ? 1 : 0; }
'''
d = tempfile.mkdtemp(prefix='lockwait.', dir=os.environ.get('TMPDIR', '/tmp')); open(d + '/t.cpp', 'w').write(src.replace('SLACK', os.environ.get('SLACK', '12'))); open(d + '/xeflip_foreign_sync.h', 'w').write(hdr)
r = subprocess.run(['clang++', '-std=c++17', '-O1', '-g', '-w', '-pthread', '-fsanitize=' + ('address,undefined' if san == 'address' else san), '-I' + d, '-I' + acc, d + '/t.cpp', '-o', d + '/t'], capture_output=True, text=True)
if r.returncode: print(r.stderr[:6000]); sys.exit(2)
try: sys.exit(subprocess.run([d + '/t'], timeout=30).returncode)
except subprocess.TimeoutExpired: print('FAIL a wait does not end'); sys.exit(1)
