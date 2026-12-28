#!/bin/bash
# HDMI head start-up: everything that can fail comes before IOFramebuffer::start, and the monitor thread waits for startManager.
# The wait and the join are taken from the source and run on pthreads.   test_intelfb_start.sh [source folder]
set -euo pipefail
FB="${1:-$(cd "$(dirname "$0")/.." && pwd)/kexts/XeGfxIntelFB}"; T="$(mktemp -d "${TMPDIR:-/tmp}/intelfb_start.XXXXXX")"; trap 'rm -rf "$T"' EXIT
line() { awk -v from="$2" -v pat="$3" 'index($0,from){p=1} p&&index($0,pat)&&$0!~/^ *\/\//{print NR; exit}' "$FB/$1"; }
before() { local a b; a=$(line "$1" "$2" "$3"); b=$(line "$1" "$2" "$4"); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && echo "PASS $3 before $4" || { echo "FAIL $3 (${a:-none}) before $4 (${b:-none})"; exit 1; }; }
before HdmiFramebuffer.hpp 'bool XeGfxHDMIFramebuffer::start(' 'armVbl()' 'IOFramebuffer::start(provider)'
before HdmiFramebuffer.hpp 'void XeGfxHDMIFramebuffer::stop(' 'fVblTimer = nullptr' 'thread_call_free('
before HdmiFramebuffer.hpp 'void XeGfxHDMIFramebuffer::free(' 'thread_call_free(fVblTimer)' 'IOLockFree(fVblSleepLock)'
sed -n '/^bool XeGfxHDMIFramebuffer::start(/,/^}/p' "$FB/HdmiFramebuffer.hpp" | sed 's|//.*||' > "$T/start.inc"
[ -s "$T/start.inc" ] && ! /usr/bin/grep -q 'IOFramebuffer::stop' "$T/start.inc" && echo "PASS start() never undoes IOFramebuffer::start" || { echo "FAIL start() calls IOFramebuffer::stop"; exit 1; }
before Reserved.hpp 'bool startManager(' 'IOCreateThread(monitorThread' 'new XeGfxHDMIFramebuffer'
before Reserved.hpp 'bool startManager(' 'fb->start(gpu)' 'monitorGo = true'
sed -n '/static void monitorThread/,/^    }/p' "$FB/Reserved.hpp" | sed -n '/IOLockLock(mgr->wakeLock);/,/IOLockUnlock(mgr->wakeLock);/{p;/Unlock/q;}' > "$T/wait.inc"
/usr/bin/grep -q monitorGo "$T/wait.inc" || { echo "FAIL the monitor does not wait for monitorGo"; exit 1; }
sed -n '/^    bool shutdown() {/,/^    }/p' "$FB/Reserved.hpp" | sed -n '/^        if (wakeLock) {/,/^        }/{p;/^        }/q;}' > "$T/join.inc"
sed -n '/bool startManager(/,/^    }/p' "$FB/Reserved.hpp" | sed -n '/IOLockLock(wakeLock);/,/IOLockUnlock(wakeLock);/p' > "$T/go.inc"
cat > "$T/t.cpp" <<'E'
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <pthread.h>
#include <time.h>
#include <unistd.h>
struct IOLock { pthread_mutex_t m = PTHREAD_MUTEX_INITIALIZER; pthread_cond_t c = PTHREAD_COND_INITIALIZER; };
using event_t = void *; enum { THREAD_UNINT, kMillisecondScale };
static void IOLockLock(IOLock *l) { pthread_mutex_lock(&l->m); } static void IOLockUnlock(IOLock *l) { pthread_mutex_unlock(&l->m); }
static void IOLockWakeup(IOLock *l, event_t, bool) { pthread_cond_broadcast(&l->c); }
static void IOLockSleep(IOLock *l, event_t, int) { pthread_cond_wait(&l->c, &l->m); }
static void clock_interval_to_deadline(unsigned ms, int, uint64_t *d) { *d = ms; }
static void IOLockSleepDeadline(IOLock *l, event_t, uint64_t ms, int) { timespec t{0, long(ms) * 1000000}; pthread_cond_timedwait_relative_np(&l->c, &l->m, &t); }
// stopping is a volatile flag set before wakeLock is taken; atomic here states that
struct Mgr { IOLock lock, *wakeLock = &lock; int wakeEvent = 0; std::atomic<bool> stopping{false}; volatile bool threadRunning = false; bool monitorGo = false, monitorSleeping = false;
    std::atomic<int> polls{0};
    static void *monitor(void *p) { auto *mgr = static_cast<Mgr *>(p);
#include "wait.inc"
        while (!mgr->stopping) { ++mgr->polls; usleep(200); }
        IOLockLock(mgr->wakeLock); mgr->threadRunning = false; IOLockWakeup(mgr->wakeLock, &mgr->wakeEvent, true); IOLockUnlock(mgr->wakeLock); return nullptr; }
    void go() {
#include "go.inc"
    }
    bool join() { stopping = true;
#include "join.inc"
        return !threadRunning; } };
int main() { int bad = 0;
    for (int i = 0; i < 300; ++i) { Mgr m; pthread_t t; m.threadRunning = true; pthread_create(&t, nullptr, Mgr::monitor, &m); const bool ok = i & 1; usleep(i % 7 * 100);
        IOLockLock(m.wakeLock); IOLockWakeup(m.wakeLock, &m.wakeEvent, true); IOLockUnlock(m.wakeLock);   // a stray wake-up, as wakeMonitor() sends
        if (m.polls) ++bad;                                  // touched the hardware before start-up was complete
        if (ok) { m.go(); for (int k = 0; k < 2000 && !m.polls; ++k) usleep(500); if (!m.polls) ++bad; }
        if (!m.join()) ++bad; pthread_join(t, nullptr); if (!ok && m.polls) ++bad; }
    printf("%s 300 start-ups, half given up: %d bad\n", bad ? "FAIL" : "PASS", bad); return bad != 0; }
E
xcrun clang++ -std=c++17 -Wall -Werror -fsanitize=thread -I"$T" "$T/t.cpp" -o "$T/t"; perl -e 'alarm 50; exec @ARGV' "$T/t"
