#!/usr/bin/env python3
"""pool3_threads.py <tree> <address|thread> [presents]: the kext's own worker (xfAsyncRun), surface marks and scanout
barrier with real threads: WindowServer with CoreDisplay's pool, the kernel's transaction queue, a GPU, a display, and a
fourth thread that sleeps, wakes, changes the display mode and switches debug.nvaccel_xeflip_pipe at random. Time runs
8 times faster (a refresh of 11.1 ms takes 1.4 ms) and stands still while the display or the GPU thread is held up by
other work on this Mac: the kext's time limits are for a dead panel or GPU, not for a busy test machine. Checks: no GPU write to the surface on the panel, every
transaction completed exactly once and in order, no standstill, no frame on the panel before the GPU has finished it.
WindowServer draws through mode changes, and now and then the GPU stalls until frames are dropped. BREAK=1 in the
environment removes the barrier of an early completion, BREAK=2 lets WindowServer draw into a surface that a dropped or
refused frame left on the panel, BREAK=3 lets a refused frame complete without waiting for the worker, BREAK=4 takes a surface
for shown although another flip is on its way: the test must fail."""
import re, subprocess, sys, tempfile, os
root = os.path.abspath(sys.argv[1]); acc = root + '/XeGfxAccel/accel/'; san = sys.argv[2]; count = sys.argv[3] if len(sys.argv) > 3 else '20000'
gl = open(acc + 'xeflip_glue.inc', encoding='utf-8').read(); nv = open(acc + 'nvrm-accel.cpp', encoding='utf-8').read(); ft = open(root + '/tests/frames_test.py', encoding='utf-8').read()
kextwaits = 'true' if 'if (head == 4 && xfAsyncAnyBusy()) xfAsyncDrain(false);' in nv else 'false'
ns = {}; exec(ft[ft.index('nv = open'):ft.index("alignas(8) static xf_u8 bar")].replace('import re', '') + "'''", {'acc': acc, 're': re}, ns)
src = ns['src']
def rep(a, b):
    global src
    assert src.count(a) == 1, (src.count(a), a[:90]); src = src.replace(a, b)
def fn(a):
    i = gl.index(a + '\n{'); return gl[i:gl.index('\n}\n', i) + 3]
rep('struct NVAccel:OSObject{};', 'struct NVAccel:OSObject{ static NVAccel*retainLive(); };')
rep('static bool xfNo(int){return false;}', 'static std::atomic<int> refusedN{0}; static bool xfNo(int){refusedN++; return false;}')
# the kext's own rule for giving up the wait for the vblank (sleep, stop, 55 ms)
rep('#include "xeflip_core.h"', '''static bool xfShowShouldAbort(unsigned long long t0, unsigned int n);
#define XF_SHOW_CLOCK_START() mach_absolute_time()
#define XF_SHOW_SHOULD_ABORT(t0, n) (xfShowShouldAbort((t0), (n)) ? 1 : 0)
#include "xeflip_core.h"''')
# faster clock, a worker thread that stays, the real barrier, atomics where the user or the display writes
rep('static uint64_t mach_absolute_time(){', '''static std::atomic<uint64_t> tickReal{0}, tickVirt{1000000000};
static uint64_t realNs(){ return (uint64_t)std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count(); }
static uint64_t mach_absolute_time(){ for(;;){ uint64_t v=tickVirt, r=tickReal; if(v!=tickVirt) continue; uint64_t d=r?(realNs()-r)*8:0; return v+(d<11100000?d:11100000); } }
static uint64_t unusedClock(){''')
rep('std::this_thread::sleep_for(std::chrono::microseconds((uint64_t)us*kSlow))', 'std::this_thread::sleep_for(std::chrono::nanoseconds(us*1000ull/8))')
src = src.replace('std::chrono::nanoseconds((dl-n)*kSlow)', 'std::chrono::nanoseconds((dl-n)/8)'); assert '(dl-n)/8' in src
rep('static void thread_call_enter(tcp c){ std::thread(c->fn,nullptr,nullptr).detach(); }', '''
static std::mutex tcM; static std::condition_variable tcV; static int tcN;
static void thread_call_enter(tcp){ std::lock_guard<std::mutex> g(tcM); tcN++; tcV.notify_one(); }''')
rep('static int gXfSurfaces,gXeFlipPipe=1;', 'static int gXfSurfaces; static std::atomic<int> gXeFlipPipe{2};')
rep('static std::atomic<int> signals{0}, hdmiSignals{0};', 'static std::atomic<int> signals{0}, hdmiSignals{0}; static void kernelSignal();')
rep('Pv_(void*,void*){ signals++; }', 'Pv_(void*,void*){ signals++; kernelSignal(); }')
i = src.index('struct XfScanoutHold {'); j = src.index('static void xfScanoutHoldClear(){xfScanoutHoldSet(0,0);}')
barrier = gl[gl.index('struct XfScanoutHold {'):gl.index('static SInt64 gCntXfDirtyRxPartial')]
src = src[:i] + 'static SInt64 gCntXfScanoutWaits,gCntXfScanoutTimeouts; static int gXeFlipHoldMaxUs=60000;\n' + barrier + src[j + len('static void xfScanoutHoldClear(){xfScanoutHoldSet(0,0);}'):]
rep('return h==3?16667u:11111u;', 'return h==3?16667u:panelUs.load();'); rep('static uint32_t nvXeHeadFrameUs(', 'static std::atomic<uint32_t> panelUs{11111}; static uint32_t nvXeHeadFrameUs(')
src += fn('static bool xfShowShouldAbort(unsigned long long t0, unsigned int n)') + fn('static bool xfAsyncBusy(const void *pipe, unsigned int txnId = 0u)') + fn('static bool xfAsyncAnyBusy(void)') + fn('static void xfAsyncDrain(bool dropNext)') + r'''
static NVAccel acc_; NVAccel*NVAccel::retainLive(){ acc_.retain(); return &acc_; }
static IOLock*gXfLock=&gXfL; static uint32_t gXfSlotDstSid[XF_SLOTS],gXfSlotOrigSid[XF_SLOTS]; static SInt64 gCntXfHomes; static uint64_t gDisplayModeChangeStartNs;
static void nvXeForeignWakeWaiters(){}
static bool xfHomeWithCopy(NVAccel*,bool=true){ if(!xf_home(&gXf)) return false; xfScanoutHoldClear(); return true; }
''' + fn('static void xfPanelSurfaceLeave(uint32_t sid)') + nv[nv.index('static void nvDisplayModeWillChangeHook(void)\n{'):nv.index('static void nvDisplayModeDidChangeHook(void)\n{')] + r'''
#include <deque>
#include <random>
#include <vector>
alignas(8) static xf_u8 bar[0x1000000]; static NVDisplayPipe pipe_; static IOService fb_;
static std::atomic<bool> quit{false}, off{false}, asleep{false}; static std::atomic<int> tick{0}; static const int PRESENTS=''' + count + r''';
static std::atomic<int> liveSlot{-1}, unfinished[3]; __attribute__((no_sanitize("thread"))) static void die(const char*w,int n){ printf("FAIL %s (present %d, mode %d, barrier %u for 0x%x, live slot %d, busy %d early %d next %d, asleep %u, mode change %d, kept %lld, not latched %d)\n",w,n,gXeFlipPipe.load(),gXfScanoutHold.active,gXfScanoutHold.dstSid,liveSlot.load(),gXfAs.busy,gXfAs.curEarlyDone,gXfAs.hasNext,gXfSleeping,gDisplayModeChanging,(long long)gCntXfKept,refusedN.load()); fflush(stdout); _Exit(1); }
__attribute__((no_sanitize("thread"))) static void latch(){ uint32_t a=*(volatile uint32_t*)(bar+XF_PLANE_SURF(0)); int s=-1; for(int i=0;i<XF_SLOTS;i++) if(gXf.base[i]==a) s=i;
  if(s>=0&&s!=liveSlot&&unfinished[s]) die("a frame is on the panel before the GPU has finished it",s); liveSlot=s; /* before the register: whoever sees the new address there must see the new slot too */ *(volatile uint32_t*)(bar+XF_PLANE_SURFLIVE(0))=a; ++*(volatile uint32_t*)(bar+XF_FRMCOUNT(0)); }
static std::atomic<uint64_t> gpuDue{0};
__attribute__((no_sanitize("thread"))) static void showBoot(){ *(volatile uint32_t*)(bar+XF_PLANE_SURF(0))=gXf.boot; } // a register: the display engine, not a second owner
static void display(){ tickReal=realNs(); while(!quit){ const uint64_t next=tickReal+11111000/8; do std::this_thread::sleep_for(std::chrono::nanoseconds(next>realNs()?next-realNs():20000)); while(!quit&&(realNs()<next||(gpuDue&&mach_absolute_time()>gpuDue+20000000)));
  tickVirt+=11111000; tickReal=realNs(); latch(); tick++; } }
static void worker(){ for(;;){ { std::unique_lock<std::mutex> g(tcM); tcV.wait(g,[]{return tcN>0||quit;}); if(quit&&!tcN) return; tcN--; } xfAsyncRun(nullptr,nullptr); } }
// CoreDisplay's pool; IOAccelDisplayPipe: one transaction at a time, on its own thread
struct Txn{ int surf; int completed; }; static std::vector<Txn> tx; static std::mutex km; static std::condition_variable kv,rv; static std::deque<int> kq; static int active=-1, performed, lastDone=-1; static bool sig; static std::atomic<int> doneN{0};
static std::mutex pm; static std::deque<int> pending; static std::atomic<int> limit_{3}; static IOSurface *S[3];
static void kernelSignal(){ std::lock_guard<std::mutex> g(km); sig=true; kv.notify_one(); }
static std::atomic<bool> refuseEarly{false}; static const bool KEXTWAITS=''' + kextwaits + r''';
static void present(int t){ // what nvXeFlip decides, with the kext's functions
  const uint64_t tws0=mach_absolute_time(); IOSurface*s=S[tx[t].surf]; const int slot=tx[t].surf; const uint32_t id=(uint32_t)t+1;
  auto full=[]{ return __atomic_load_n(&gXfAs.busy,__ATOMIC_ACQUIRE)&&__atomic_load_n(&gXfAs.hasNext,__ATOMIC_ACQUIRE); }; while(full()&&mach_absolute_time()<tws0+13900000) IODelay(500);
  IOLock*al=xfAsLock(); IOLockLock(al);
  const bool before=refuseEarly||__atomic_load_n(&gXfSleeping,__ATOMIC_ACQUIRE);
  if(before||__atomic_load_n(&gDisplayModeChanging,__ATOMIC_ACQUIRE)||__atomic_load_n(&gXfAs.stop,__ATOMIC_ACQUIRE)){ IOLockUnlock(al);
    // the order of the kext: a late refusal waits in nvXeFlip; an early one (asleep, xeflip off, size, format) only at the copy
    if(!before||(KEXTWAITS&&BREAK!=3)||nvSurfWaitReady(s->id)) xfAsyncDrain(false); return; } // refused: copied or dropped, complete
  s->retain(); pipe_.retain(); fb_.retain(); xfAheadPresentLocked(s->id,tws0,11111);
  if(__atomic_load_n(&gXfAs.busy,__ATOMIC_ACQUIRE)){ IOSurface*old=gXfAs.nextS; bool so=old&&xfPipeShouldSignalOverwrite(1,gXfAs.curEarlyDone,1);
    gXfAs.nextS=s; gXfAs.nextWaitSid=gXfAs.nextDstSid=gXfAs.nextOrigSid=s->id; gXfAs.nextTxnId=id; gXfAs.nextSlot=slot; gXfAs.nextPipe=&pipe_; gXfAs.nextFb=&fb_; gXfAs.nextSubAbs=tws0; __atomic_store_n(&gXfAs.hasNext,1,__ATOMIC_RELEASE); IOLockUnlock(al);
    if(old){ old->release(); pipe_.release(); fb_.release(); if(so) kernelSignal(); } return; }
  const int lv=liveSlot; const xf_u32 live=lv<0?gXf.boot:xf_slot_addr(&gXf,lv);
  const int early=xfPipeCanEarlyStartAdaptive(xfAheadWantsEarly(&gXfAhead,gXeFlipPipe),1,1,id,gXf.boot,xf_slot_addr(&gXf,slot),live,gXeWsReadyEmaUs,__atomic_load_n(&gXfReadyUs,__ATOMIC_RELAXED),11111);
  __atomic_store_n(&gXfAs.pipe,(void*)&pipe_,__ATOMIC_RELEASE); gXfAs.fb=&fb_; gXfAs.s=s; gXfAs.waitSid=gXfAs.dstSid=gXfAs.origSid=s->id; gXfAs.txnId=id; gXfAs.slot=gXfAs.curSlot=slot; gXfAs.curEarlyDone=early; gXfAs.subAbs=tws0; gXfAs.nextSlot=-1; gXfAs.nextS=nullptr;
  if(early&&lv>=0&&lv!=slot&&BREAK!=1) xfScanoutHoldSet(S[lv]->id,0,live); else xfScanoutHoldClear();
  if(early) OSAddAtomic64(1,&gCntXfEarlyDone);
  __atomic_store_n(&gXfAs.busy,1,__ATOMIC_RELEASE); static thread_call c{xfAsyncRun}; thread_call_enter(&c); IOLockUnlock(al); }
static void completed(int t){ if(tx[t].completed++) die("a transaction completed twice",t); if(t!=lastDone+1) die("transactions completed out of order",t); lastDone=t; doneN++;
  std::lock_guard<std::mutex> g(pm); size_t i=0; while(i<pending.size()&&pending[i]!=tx[t].surf) i++; if(i<pending.size()) pending.erase(pending.begin(),pending.begin()+(long)i); rv.notify_all(); }
static void kernel(){ std::unique_lock<std::mutex> g(km); for(;;){ if(active<0){ if(!kq.empty()){ active=kq.front(); kq.pop_front(); int t=active; g.unlock(); present(t); g.lock(); } else if(quit) return; }
    if(active>=0){ int t=active; g.unlock(); bool b=xfAsyncBusy(&pipe_,(unsigned)t+1); g.lock(); if(!b){ active=-1; g.unlock(); completed(t); g.lock(); continue; } }
    if(!sig) kv.wait(g,[]{return sig||(active<0&&!kq.empty())||quit;}); sig=false; } }
// the GPU: one frame after the other; marks the surface ready at the end
static std::mutex holds; struct Job{ int surf,n; unsigned us; }; static std::mutex gm; static std::condition_variable gv; static std::deque<Job> jobs;
static void notOnPanel(int s,int n){ if(!off&&liveSlot==s&&!off) die("the GPU writes the surface on the panel",n); }
static void gpu(){ for(;;){ Job j; { std::unique_lock<std::mutex> g(gm); gv.wait(g,[]{return !jobs.empty()||quit;}); if(jobs.empty()) return; j=jobs.front(); jobs.pop_front(); gpuDue=mach_absolute_time()+j.us*1000ull; }
    notOnPanel(j.surf,j.n); gpuDue=mach_absolute_time()+j.us*1000ull; IODelay(j.us); notOnPanel(j.surf,j.n); gpuDue=0; std::lock_guard<std::mutex> h(holds); if(--unfinished[j.surf]==0&&(BREAK||j.n%397!=5)) nvSurfMark(S[j.surf]->id,false); } } // the driver: one READY when nothing writes the surface any more; now and then it is lost
// the GPU never finishes frame B while A is on the panel, no early completion: WindowServer may draw into A only after A has left the panel
static void leaveTest(uint32_t us){ panelUs=us; gXeFlipPipe=0; auto wait=[](int n){ int t=tick; while(tick<t+n) IODelay(300); };
  tx[0].surf=0; present(0); while(__atomic_load_n(&gXfAs.busy,__ATOMIC_ACQUIRE)) IODelay(300); wait(3); if(liveSlot!=0) die("leave test: A is not on the panel",(int)us);
  nvSurfMark(S[1]->id,true); tx[0].surf=1; present(0); uint64_t t=mach_absolute_time(); xfPanelSurfaceLeave(S[0]->id); int ms=(int)(nvXeUs(t)/1000); if(liveSlot==0) die("WindowServer draws into the surface on the panel after a wait of (ms)",ms);
  nvSurfMark(S[1]->id,false); while(__atomic_load_n(&gXfAs.busy,__ATOMIC_ACQUIRE)) IODelay(300); wait(3); tx[0].surf=0; present(0); while(__atomic_load_n(&gXfAs.busy,__ATOMIC_ACQUIRE)) IODelay(300); wait(3);
  const int lim=(int)(xfSurfHardWedgeNs(us)/1000000)+2*(int)us/1000+60; int dead=1<<30; // the worker hangs. This clock runs eight times as fast, so a machine that stands still for a moment spoils a try
  for(int tries=0;tries<3&&dead>lim+100;tries++){ __atomic_store_n(&gXfAs.busy,1,__ATOMIC_RELEASE); t=mach_absolute_time(); xfPanelSurfaceLeave(S[0]->id); dead=(int)(nvXeUs(t)/1000); __atomic_store_n(&gXfAs.busy,0,__ATOMIC_RELEASE); xfScanoutHoldClear(); }
  printf("refresh of %u us: A left the panel after %d ms, given up after %d ms with a dead worker (limit %d)\n",us,ms,dead,lim); if(dead>lim+100) die("the wait is not limited",dead); }
// frame A is complete early and on its way to the panel, a mode change begins, frame B is refused: B's completion makes A's
// surface free, so the refusal must not return before A is on the panel
__attribute__((no_sanitize("thread"))) static bool sentToPanel(int k){ return *(volatile uint32_t*)(bar+XF_PLANE_SURF(0))==xf_slot_addr(&gXf,k); } // a register, as in showBoot
static void refuseTest(int way){ static const char*const names[]={"mode change","mode change, refused early (xeflip off, size, format, no slot)","asleep","stop"};
  gXeFlipPipe=1; for(int k=0;k<3;k++) nvSurfMark(S[k]->id,false); showBoot(); const int at=tick; while(tick<at+3) IODelay(300);
  const SInt64 e=gCntXfEarlyDone; tx[0].surf=0; present(0); if(gCntXfEarlyDone!=e+1) die("refuse test: A is not completed early",way);
  while(!sentToPanel(0)) IODelay(50);
  if(way<2) __atomic_store_n(&gDisplayModeChanging,1,__ATOMIC_RELEASE); if(way==1) refuseEarly=true; if(way==2) __atomic_store_n(&gXfSleeping,1u,__ATOMIC_RELEASE); if(way==3) __atomic_store_n(&gXfAs.stop,1,__ATOMIC_RELEASE);
  nvSurfMark(S[1]->id,true); tx[0].surf=1; present(0); // asleep and stopped the worker ends its wait itself, so only the worker counts there
  if(__atomic_load_n(&gXfAs.busy,__ATOMIC_ACQUIRE)||(way<2&&sentToPanel(0)&&liveSlot!=0)) die(names[way],way);
  nvSurfMark(S[1]->id,false); __atomic_store_n(&gDisplayModeChanging,0,__ATOMIC_RELEASE); refuseEarly=false; __atomic_store_n(&gXfSleeping,0u,__ATOMIC_RELEASE); __atomic_store_n(&gXfAs.stop,0,__ATOMIC_RELEASE);
  while(__atomic_load_n(&gXfAs.busy,__ATOMIC_ACQUIRE)) IODelay(300); printf("a refused frame waits for the one before it: %s\n",names[way]); }
// the worker has written frame A and gives its wait up, because sleep or a stop begins: A still reaches the panel at the next
// vblank, whatever is on it now. Way 0: the kext goes back to the boot framebuffer and lets A's memory go, so A must not come any
// more. Way 1: the next frame is B, which is still on the panel: it must stay there.
static void armedTest(int way){ auto wait=[](int n){ int t=tick; while(tick<t+n) IODelay(300); }; auto idle=[]{ while(__atomic_load_n(&gXfAs.busy,__ATOMIC_ACQUIRE)) IODelay(300); };
  gXeFlipPipe=0; for(int tries=0;tries<20;tries++){ showBoot(); wait(3); if(way){ tx[0].surf=1; present(0); idle(); wait(2); } const int before=liveSlot;
    __atomic_store_n(&gXf.pending,way?gXf.front:gXf.boot,__ATOMIC_RELAXED); wait(1); tx[0].surf=0; present(0); while(!sentToPanel(0)) IODelay(20);
    if(way) __atomic_store_n(&gXfAs.stop,1,__ATOMIC_RELEASE); else __atomic_store_n(&gXfSleeping,1u,__ATOMIC_RELEASE); xfAsyncDrain(true); const bool inTime=liveSlot==before;
    if(!way){ IOLockLock(gXfLock); xfHomeWithCopy(nullptr); IOLockUnlock(gXfLock); } __atomic_store_n(&gXfAs.stop,0,__ATOMIC_RELEASE); __atomic_store_n(&gXfSleeping,0u,__ATOMIC_RELEASE);
    if(way){ tx[0].surf=1; present(0); idle(); } wait(3); if(!inTime) continue; if(liveSlot!=before) die(way?"a frame given up came back over the one shown after it":"a frame given up at sleep is on the panel after its memory was let go",way);
    printf("a flip written and given up does not come back: %s\n",way?"another frame follows":"sleep"); return; } die("armed test: the display was always faster",way); }
// WindowServer draws nothing while the display sleeps; a stop and a mode change are only ours, it goes on through them
static std::atomic<int> changes{0};
static void trouble(){ std::mt19937 r(SEED+5); while(!quit){ IOSleep((500+r()%3000)/TROUBLE); if(quit) break; int k=r()%5; if(k==4){ limit_=2+(int)(r()%2); continue; } if(k==3){ gXeFlipPipe=(int)(r()%3); continue; }
    if(k==1&&BREAK==1) continue; if(k==1){ nvDisplayModeWillChangeHook(); IOSleep(r()%60); __atomic_store_n(&gDisplayModeChanging,0,__ATOMIC_RELEASE); changes++; continue; }
    off=true; asleep=k==0; if(k==0) __atomic_store_n(&gXfSleeping,1u,__ATOMIC_RELEASE); else __atomic_store_n(&gXfAs.stop,1,__ATOMIC_RELEASE);
    if(IOLock*sl=xfScanoutLock()){ IOLockLock(sl); IOLockWakeup(sl,&gXfScanoutHold,false); IOLockUnlock(sl); }
    xfAsyncDrain(true); IOSleep(r()%60); showBoot(); int t=tick; while(tick<t+2&&!quit) IODelay(500);
    __atomic_store_n(&gXfSleeping,0u,__ATOMIC_RELEASE); __atomic_store_n(&gXfAs.stop,0,__ATOMIC_RELEASE); off=false; asleep=false; } }
int main(){ setvbuf(stdout,nullptr,_IONBF,0); gXf.placed=XF_SLOTS; tx.resize(PRESENTS); for(auto&t:tx) t={-1,0};
  gXf.bar=bar; gXf.pipe=0; gXf.boot=0x80000000u; for(int i=0;i<XF_SLOTS;i++) gXf.base[i]=0xb0000000u+0x1000000u*i; for(int i=0;i<3;i++){ S[i]=new IOSurface(0x20+i); gXfSlotDstSid[i]=gXfSlotOrigSid[i]=0x20+i; }
  xf_wr(bar,XF_TRANSCONF(0),0xc0000000u); xf_wr(bar,XF_PLANE_CTL(0),0x84000008u); xf_wr(bar,XF_PLANE_SIZE(0),(1599u<<16)|2559u); xf_wr(bar,XF_PLANE_SURF(0),gXf.boot); xf_wr(bar,XF_PLANE_SURFLIVE(0),gXf.boot); gXfPollBar=bar; xfAsLock(); xfScanoutLock();
  std::thread th0[]={std::thread(display),std::thread(worker)}; if(!BREAK) for(uint32_t us:{6944u,8333u,11111u,16667u,20833u,25000u}) leaveTest(us); panelUs=11111; if(!BREAK||BREAK==3) for(int w=0;w<4;w++) if(ONLYWAY<0||w==ONLYWAY) refuseTest(w); if(!BREAK||BREAK==4) for(int w=0;w<2;w++) if(ONLYWAY<0||w==ONLYWAY) armedTest(w); gXeFlipPipe=2; tx[0]={-1,0}; { std::lock_guard<std::mutex> g(km); sig=false; }
  std::thread th[]={std::thread(kernel),std::thread(gpu),std::thread(trouble)};
  std::thread dog([]{ int l=-1; while(!quit){ int d=doneN; if(d==l) die("standstill: no transaction completed for 10 s",d); l=d; for(int i=0;i<100&&!quit;i++) std::this_thread::sleep_for(std::chrono::milliseconds(100)); } });
  std::mt19937 r(SEED+1); int pool=0, stalls=0;
  for(int n=0;n<PRESENTS;n++){ int t=tick; if(n%5000<4000) while(tick==t) IODelay(700); while(asleep) IODelay(700); IODelay(500); // the timer after the vblank; now and then frames without a pause
    int s; { std::unique_lock<std::mutex> g(pm); auto freeS=[&]{ for(int i=0;i<pool;i++){ bool u=false; for(int p:pending) u|=p==i; if(!u) return i; } return pool<limit_?pool:-1; }; while((s=freeS())<0) rv.wait_for(g,std::chrono::microseconds(520)); if(s==pool) pool++; }
    IODelay(1000+r()%8000); for(int i=0;i<50;i++){ SInt64 z=__atomic_load_n(&gCntXfScanoutTimeouts,__ATOMIC_RELAXED); if(BREAK) xfScanoutHoldWait(S[s]->id); else xfPanelSurfaceLeave(S[s]->id); if(__atomic_load_n(&gCntXfScanoutTimeouts,__ATOMIC_RELAXED)==z) break; stalls++; } // its limit of 60 ms (7 ms here) is for a dead panel; a busy Mac holds up our worker for longer
    notOnPanel(s,n); { std::lock_guard<std::mutex> h(holds); unfinished[s]++; } nvSurfMark(S[s]->id,true); { std::lock_guard<std::mutex> g(gm); jobs.push_back({s,n,(unsigned)(r()%300||BREAK==1?500+r()%9000:150000+r()%250000)}); gv.notify_one(); }
    { std::lock_guard<std::mutex> g(pm); pending.push_back(s); } { std::lock_guard<std::mutex> g(km); tx[n].surf=s; kq.push_back(n); kv.notify_one(); }
    if(r()%200==0) IOSleep(r()%300); }
  while(doneN<PRESENTS) IOSleep(5);
  quit=true; { std::lock_guard<std::mutex> g(km); kv.notify_all(); } { std::lock_guard<std::mutex> g(gm); gv.notify_all(); } { std::lock_guard<std::mutex> g(tcM); tcV.notify_all(); } for(auto&t:th) t.join(); for(auto&t:th0) t.join(); dog.join();
  for(int i=0;i<3;i++) if(S[i]->ref!=1) die("a surface reference is left over",i); if(pipe_.ref!=1||fb_.ref!=1) die("a pipe or framebuffer reference is left over",0);
  printf("%d presents, each completed once and in order; %lld on the panel, %lld early, %lld waits at the barrier, %lld refreshes missed, %lld kept and %d not latched (stall, stop, sleep, mode change), %d mode changes, %lld times the boot framebuffer took a surface's place; %d waits repeated because the test was held up\n",PRESENTS,(long long)gCntXfFlips,(long long)gCntXfEarlyDone,(long long)gCntXfScanoutWaits,(long long)gCntXfMissed,(long long)gCntXfKept,refusedN.load(),changes.load(),(long long)gCntXfHomes,stalls); }
'''
d = tempfile.mkdtemp(prefix='pool3.', dir=os.environ.get('TMPDIR', '/tmp')); open(d + '/t.cpp', 'w').write(src)
if os.environ.get('BREAK') == '4':
    core = open(acc + 'xeflip_core.h', encoding='utf-8').read(); cut = ' && (last & ~0xfffu) == surf &&\n\t       (!x->written || x->written == surf)'; assert core.count(cut) == 1; open(d + '/xeflip_core.h', 'w').write(core.replace(cut, ''))
elif os.environ.get('READLIVE'): # a display engine whose PLANE_SURF reads back the address on the panel, not the last one written
    core = open(acc + 'xeflip_core.h', encoding='utf-8').read(); cut = 'const xf_u32 last = xf_rd(x->bar, XF_PLANE_SURF(x->pipe));'; assert core.count(cut) == 1
    core = core.replace(cut, 'const xf_u32 last = live;')
    if os.environ['READLIVE'] == '2': cut = '(!x->written || x->written == surf)'; assert core.count(cut) == 1; core = core.replace(cut, '1')
    open(d + '/xeflip_core.h', 'w').write(core)
r = subprocess.run(['clang++', '-std=c++17', '-O1', '-g', '-w', '-fsanitize=' + ('address,undefined' if san == 'address' else san), '-DBREAK=' + os.environ.get('BREAK', '0'), '-DTROUBLE=' + os.environ.get('TROUBLE', '1'), '-DONLYWAY=' + os.environ.get('WAY', '-1'), '-DSEED=' + os.environ.get('SEED', '0'), '-I' + d, '-I' + acc, d + '/t.cpp', '-o', d + '/t'], capture_output=True, text=True)
if r.returncode: print(r.stderr[:5000]); sys.exit(2)
sys.exit(subprocess.run([d + '/t'], env=dict(os.environ, TSAN_OPTIONS='halt_on_error=0 exitcode=66')).returncode)
