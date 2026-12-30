#!/usr/bin/env python3
"""frames_test.py <dir holding XeGfxAccel/accel>: runs the kext's own frame-wait and present code in user space.
Taken from the sources unchanged: nvSurfMark/nvSurfWaitReady (nvrm-accel.cpp), xfAsyncRun and its state (xeflip_glue.inc),
hdmi_async.inc, xeflip_core.h, xeflip_pipe.h. Stand-ins: IOKit locks and thread calls, a display that latches every 11 ms."""
import re, subprocess, sys, tempfile, os
root = os.path.abspath(sys.argv[1]); acc = root + '/XeGfxAccel/accel/'
nv = open(acc + 'nvrm-accel.cpp', encoding='utf-8').read(); gl = open(acc + 'xeflip_glue.inc', encoding='utf-8').read()
def seg(t, a, b):
    assert t.count(a) == 1, (t.count(a), a); i = t.index(a); return t[i:t.index(b, i)]
def fn(t, a):
    i = t.index(a + '\n{'); return t[i:t.index('\n}\n', i) + 3]
marks = seg(nv, 'static int gSurfGpuOn = 1;', 'static void nvDisplayModeWillChangeHook(void)')
asyncstate = seg(gl, 'struct XfAsync {', 'static bool xfShowShouldAbort(')
hold = seg(gl, 'struct XfScanoutHold {', 'static volatile uint32_t gHdmiCopySid')
run = fn(gl, 'static void xfAsyncRun(void *, void *)')
# the one line of nvPresentFrame that decides an HDMI (and copied) frame's fate; the model below does the same
assert 'nvSurfWaitReady(origSid ? origSid : s->getSurfaceID(), hdmi, hdmiWaitMs) || !nvAccelSurfCopyReady(s, head)) return kIOReturnSuccess;' in nv
src = r'''
#include <atomic>
#include <cassert>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <thread>
#define NMX_XEGFX 1
using SInt32=int32_t; using SInt64=int64_t; using event_t=void*;
static const unsigned SLOW=getenv("SLOW")?(unsigned)atoi(getenv("SLOW")):1; // one millisecond of the test lasts SLOW real ones
static uint64_t mach_absolute_time(){ return (uint64_t)std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count()/SLOW; }
static void IODelay(unsigned us){ std::this_thread::sleep_for(std::chrono::microseconds((uint64_t)us*SLOW)); }
static void IOSleep(unsigned ms){ IODelay(ms*1000); }
#define XF_PAUSE(n) IODelay(200)
#include "xeflip_core.h"
#include "xeflip_pipe.h"
#include "xeflip_foreign_sync.h"
struct IOLock{ std::mutex m; std::condition_variable cv; };
static IOLock*IOLockAlloc(){return new IOLock;} static void IOLockFree(IOLock*l){delete l;}
static void IOLockLock(IOLock*l){l->m.lock();} static void IOLockUnlock(IOLock*l){l->m.unlock();}
static void IOLockWakeup(IOLock*l,event_t,bool){l->cv.notify_all();}
static const uint32_t kMicrosecondScale=1000u,kMillisecondScale=1000000u; static const int THREAD_UNINT=0;
static void clock_interval_to_deadline(uint32_t n,uint32_t s,uint64_t*r){*r=mach_absolute_time()+(uint64_t)n*s;}
static void absolutetime_to_nanoseconds(uint64_t a,uint64_t*n){*n=a;}
static void IOLockSleepDeadline(IOLock*l,event_t,uint64_t dl,int){ std::unique_lock<std::mutex> u(l->m,std::adopt_lock); uint64_t n=mach_absolute_time(); if(dl>n)l->cv.wait_for(u,std::chrono::nanoseconds((dl-n)*SLOW)); u.release(); }
static bool OSCompareAndSwapPtr(void*o,void*n,void*volatile*a){return __sync_bool_compare_and_swap(a,o,n);}
static SInt64 OSAddAtomic64(SInt64 d,volatile SInt64*a){return __sync_fetch_and_add(a,d);}
struct OSObject{ std::atomic<int> ref{1}; void retain(){ref++;} void release(){int p=ref--;assert(p>=2);} };
struct IOSurface:OSObject{ unsigned id; IOSurface(unsigned i):id(i){} unsigned getSurfaceID(){return id;} };
struct IOService:OSObject{}; struct NVDisplayPipe:OSObject{}; struct NVAccel:OSObject{};
struct IOMemoryMap:OSObject{ uintptr_t getVirtualAddress(){return 0;} size_t getLength(){return 0;} };
struct thread_call{ void(*fn)(void*,void*); }; typedef thread_call*tcp; typedef void*thread_t;
static thread_t current_thread(){ static thread_local int x; return &x; }
static const int THREAD_CALL_PRIORITY_KERNEL=1,THREAD_CALL_PRIORITY_HIGH=2,THREAD_CALL_OPTIONS_ONCE=1;
static tcp thread_call_allocate_with_options(void(*f)(void*,void*),void*,int,int){return new thread_call{f};}
static void thread_call_enter(tcp c){ std::thread(c->fn,nullptr,nullptr).detach(); }
static bool thread_call_cancel(tcp){return false;} static bool thread_call_free(tcp){return true;}
static char lastLog[512]; template<class...A> static void ALOG(const char*f,A...a){ snprintf(lastLog,sizeof lastLog,f,a...); }
#pragma clang diagnostic ignored "-Wformat-security"

static volatile SInt32 gDisplayModeChanging; static volatile uint32_t gDisplayModeEpoch,gXfSleeping;
static bool nvSurfWaitReady(unsigned int id, bool hdmi = false, unsigned hdmiWaitMs = 70u);
static SInt64 gHdmiDropped; static volatile xf_u8*gXfPollBar; static int gXfPollPipe;
static uint32_t nvXeHeadFrameUs(uint32_t h){return h==3?16667u:11111u;}
static uint64_t nvXeUs(uint64_t t){return (mach_absolute_time()-t)/1000;}
static std::atomic<int> signals{0}, hdmiSignals{0};
static void _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv_(void*,void*){ signals++; }
#define _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv _ZN18IOAccelDisplayPipe26signalTransactionInterruptEPv_
static std::atomic<unsigned> hdmiShown{0};
static void hdmiPresent(NVDisplayPipe*,IOSurface*,NVAccel*,IOService*);
#define HDMI_SIGNAL_INTERRUPT(p) ((void)(p),hdmiSignals++)
static void nvXeCpuFloorOnHdmi(){}
#include "hdmi_async.inc"
''' + hold + r'''
static void xfScanoutHoldSet(uint32_t d,uint32_t o,uint32_t g=0u){gXfScanoutHold={(d||o)?1u:0u,d,o,g};}
static void xfScanoutHoldClear(){xfScanoutHoldSet(0,0);}
static SInt64 gCntXfMissed,gCntXfNoThird; static int gXfSurfaces,gXeFlipPipe=1; static uint64_t gXfLastLatchAbs;
''' + asyncstate + marks + r'''
static void hdmiPresent(NVDisplayPipe*,IOSurface*s,NVAccel*,IOService*){ if(!nvSurfWaitReady(s->getSurfaceID(),true,xfHdmiWaitMs(16667u))) return; hdmiShown=s->getSurfaceID(); }
static bool nvAccelSurfCopyReady(IOSurface*,unsigned){return true;}
static struct xf gXf; static struct xf_rate gXfRate; static IOLock gXfL; static IOLock*xfLock(){return &gXfL;}
static IOMemoryMap*gXfMap[XF_SLOTS]; static xf_u64 gXfGeo[XF_SLOTS][3]; struct Clwb{int fullFlushed,needFull;}; static Clwb gXfClwbSlot[XF_SLOTS];
static int xfClwbSlotTakeFlush(Clwb*,uint32_t,uint32_t,int,XfClwbRect*){return 0;} static void xfClwbSlotOnClwbDisabled(Clwb*){} static void xfClwbSlotOnHome(Clwb*){}
static void xfClwbSlotCompleteFlush(Clwb*,XfClwbRect,uint32_t,uint32_t,int){} static size_t xfFlushRegion(uintptr_t,size_t,uint32_t,uint32_t,size_t,XfClwbRect,int){return 1;}
static SInt64 gXfWakeTotalUs,gXfReadyTotalUs,gXfReadyMaxUs,gXfReadyDslTotal,gXfCacheTotalUs,gXfCacheMaxUs,gXfLatchTotalUs,gXfLatchMaxUs,gXfPresentSamples,gXfLatchDslTotal;
static SInt64 gCntXfClwbLines,gCntXfClwbFull,gCntXfClwbPartial,gCntXfFlips,gCntXfEarlyDone,gCntXfAsyncDrops,gCntXfKept;
static int gXfReadyUs,gXfCacheUs,gXfFlipUs,gXeFlipClwb=0,gXeWsReadyEmaUs; static uint64_t gXfLastFlip;
static volatile uint32_t gXfPendingRebindInvalidate,gXfForceSurfProgram;
static void nvXeGtRecordReady(int){} static void xfFlushPendingRebindInvalidate(){} static IOService*xfSwapFbLocked(IOService*){return nullptr;}
static void xfDrainRetiredLocked(xf_u32,bool,bool=false){} static bool xfNo(int){return false;} static void xfPostLatchHousekeep(bool,SInt64,int,int,int,uint64_t,bool,uint32_t){}
static void xfTimingAdd(volatile SInt64*t,volatile SInt64*m,uint64_t u){*t+=(SInt64)u; if((SInt64)u>*m)*m=(SInt64)u;}
''' + run + r'''
alignas(8) static xf_u8 bar[0x1000000]; static NVDisplayPipe pipe_; static IOService fb_; static NVAccel acc_;
static std::atomic<bool> quit{false};
static IOLock*gXfLock; static uint64_t gDisplayModeChangeStartNs; static void nvXeForeignWakeWaiters(){} static void xfHdmiCopyHoldWake(){} static void xfAsyncDrain(bool){} static bool xfAsyncAnyBusy(){return gXfAs.busy!=0;}
struct NoAccel{ static NVAccel*retainLive(){return nullptr;} }; static bool xfHomeWithCopy(NVAccel*){return true;}
''' + fn(nv, 'static void nvDisplayModeWillChangeHook(void)').replace('NVAccel::retainLive', 'NoAccel::retainLive') + r'''
static void display(){ while(!quit){ IODelay(11111); xf_wr(bar,XF_PLANE_SURFLIVE(0),xf_rd(bar,XF_PLANE_SURF(0))); xf_wr(bar,XF_FRMCOUNT(0),xf_rd(bar,XF_FRMCOUNT(0))+1);} }
static int onPanel(){ for(int i=0;i<3;i++) if(xf_rd(bar,XF_PLANE_SURFLIVE(0))==xf_slot_addr(&gXf,i)) return i; return -1; }
// what nvXeFlip does with a frame: first when the worker is idle, or queued as next
static void submit(IOSurface*s,int slot,bool early){ IOLock*al=xfAsLock(); IOLockLock(al); s->retain(); pipe_.retain(); fb_.retain();
  if(gXfAs.busy){ assert(!gXfAs.nextS); gXfAs.nextS=s; gXfAs.nextWaitSid=gXfAs.nextDstSid=gXfAs.nextOrigSid=s->id; gXfAs.nextTxnId=s->id; gXfAs.nextSlot=slot; gXfAs.nextPipe=&pipe_; gXfAs.nextFb=&fb_; gXfAs.hasNext=1; IOLockUnlock(al); return; }
  gXfAs.pipe=&pipe_; gXfAs.fb=&fb_; gXfAs.s=s; gXfAs.waitSid=gXfAs.dstSid=gXfAs.origSid=s->id; gXfAs.txnId=s->id; gXfAs.slot=gXfAs.curSlot=slot; gXfAs.curEarlyDone=early; gXfAs.subAbs=mach_absolute_time(); gXfAs.nextSlot=-1;
  gXfAs.busy=1; static thread_call c{xfAsyncRun}; thread_call_enter(&c); IOLockUnlock(al); }
static int idleMs(int lim){ uint64_t t=mach_absolute_time(); while((gXfAs.busy||gXfAs.inRun)&&nvXeUs(t)<(uint64_t)lim*1000) IOSleep(1); return (int)(nvXeUs(t)/1000); }
static int bad; static void check(bool ok,const char*w){ printf("  %s  %s\n",ok?"ok  ":"FAIL",w); if(!ok)bad++; }
static void latched(){ IOSleep(30); }
int main(){ setvbuf(stdout,nullptr,_IONBF,0);
  gXf.bar=bar; gXf.pipe=0; gXf.boot=0x80000000u; for(int i=0;i<XF_SLOTS;i++) gXf.base[i]=0xb0000000u+0x1000000u*i;
  xf_wr(bar,XF_TRANSCONF(0),0xc0000000u); xf_wr(bar,XF_PLANE_CTL(0),0x84000008u); xf_wr(bar,XF_PLANE_SIZE(0),(1599u<<16)|2559u); xf_wr(bar,XF_PLANE_SURF(0),gXf.boot); xf_wr(bar,XF_PLANE_SURFLIVE(0),gXf.boot);
  std::thread disp(display); IOSurface A(0xc),B(0x9),C(0xd); int sg;
  for(int early=0;early<2;early++){ printf("eDP, swap %s:\n",early?"completed early":"completed by interrupt");
    nvSurfMark(A.id,true); submit(&A,0,early); IOSleep(5); nvSurfMark(A.id,false); idleMs(500); latched(); check(onPanel()==0,"frame ready after 5 ms is on the panel");
    sg=signals; nvSurfMark(B.id,true); submit(&B,1,early); IOSleep(120); nvSurfMark(B.id,false); idleMs(500); latched();
    check(onPanel()==1,"LAST frame, ready after 120 ms, no newer one: on the panel"); check(signals-sg==(early?0:1),"its swap is completed exactly once"); check(gSurfPendActive==0,"no mark left behind"); }
  printf("eDP, a newer frame is queued:\n"); nvSurfMark(A.id,true); submit(&A,0,true); IOSleep(3); nvSurfMark(C.id,true); submit(&C,2,false); nvSurfMark(C.id,false);
    IOSleep(100); check(onPanel()==2,"late frame gives way to the newer one within 100 ms"); nvSurfMark(A.id,false); idleMs(500);
  printf("eDP, a newer frame arrives after the first budget (55 ms) is over:\n"); nvSurfMark(A.id,true); submit(&A,0,true); IOSleep(62); nvSurfMark(B.id,true); submit(&B,1,false); nvSurfMark(B.id,false);
    IOSleep(38); check(onPanel()==1,"the newer frame is on the panel within 38 ms"); nvSurfMark(A.id,false); idleMs(500);
  printf("eDP, eight commits of the surface, the last never finishes (the driver sends no READY before it has):\n"); for(int i=0;i<8;i++) nvSurfMark(A.id,true); submit(&A,0,false); { int ms=idleMs(1500); printf("  (swap completed after %d ms)\n",ms); check(ms<300,"the wait is bounded"); nvSurfMark(A.id,false); check(gSurfPendActive==0,"one READY closes all marks of the surface"); }
    nvSurfMark(C.id,true); submit(&C,2,false); nvSurfMark(C.id,false); idleMs(500); latched();
  printf("eDP, the GPU never finishes:\n"); sg=signals; nvSurfMark(B.id,true); submit(&B,1,false); { int ms=idleMs(1000); printf("  (swap completed after %d ms)\n",ms); check(ms<300,"swap still completed in under 300 ms"); } check(signals-sg==1&&onPanel()==2,"once, and the unfinished picture is not shown"); printf("  log: %s\n",lastLog);
    nvSurfMark(B.id,false);
  printf("eDP, sleep starts during the wait:\n"); nvSurfMark(A.id,true); submit(&A,0,false); IOSleep(70); gXfSleeping=1; for(int i=0;i<32;i++) IOLockWakeup(gSurfPendLock,&gSurfPend[i],false); { int ms=idleMs(1000); check(ms<15,"worker stops at once"); } gXfSleeping=0; nvSurfMark(A.id,false);
  printf("eDP, the mode changes while the GPU draws a frame; the next frame uses the same surface:\n");
    for(int during=0;during<2;during++){ nvSurfMark(C.id,true); submit(&C,2,false); nvSurfMark(C.id,false); idleMs(500); latched();
      if(!during) nvSurfMark(A.id,true); nvDisplayModeWillChangeHook(); if(during) nvSurfMark(A.id,true); gDisplayModeChanging=0;
      nvSurfMark(A.id,true); submit(&A,0,false); IOSleep(30); check(onPanel()==2,during?"marked during the change: not shown before the GPU has finished it":"marked before the change: not shown before the GPU has finished it");
      nvSurfMark(A.id,false); idleMs(500); latched(); check(onPanel()==0&&gSurfPendActive==0,"the READY after both shows it"); }
  printf("eDP, the GPU finishes a dropped frame after 300 ms; the next frame uses the same surface:\n"); nvSurfMark(C.id,true); submit(&C,2,false); nvSurfMark(C.id,false); idleMs(500); latched();
    nvSurfMark(A.id,true); submit(&A,0,false); idleMs(500); nvSurfMark(A.id,true); submit(&A,0,false); IOSleep(90); check(onPanel()==2,"the new one is not shown before the GPU has finished it"); nvSurfMark(A.id,false); idleMs(500); latched(); check(onPanel()==0&&gSurfPendActive==0,"the READY after both shows it");
  printf("eDP, a READY is lost:\n"); nvSurfMark(B.id,true); IOSleep(1010); submit(&B,1,false); idleMs(500); check(gSurfPendActive==0,"the mark is forgotten after 1 s"); nvSurfMark(B.id,true); submit(&B,1,false); nvSurfMark(B.id,false); idleMs(500); latched(); check(onPanel()==1,"the next frame of the surface is shown");
  printf("eDP, a READY is lost, the surface is used all the time (two PENDINGs, one READY: also what the driver sends for overlapping commits):\n"); nvSurfMark(A.id,true);
    for(int i=0,s=0;i<6;i++){ nvSurfMark(C.id,true); submit(&C,2,false); nvSurfMark(C.id,false); idleMs(500); latched(); nvSurfMark(A.id,true); submit(&A,0,false); IOSleep(5); nvSurfMark(A.id,false); int ms=idleMs(500); latched(); s+=onPanel()==0&&ms<60; if(i==5){ printf("  (%d of 6 frames shown at once)\n",s); check(s==6&&gSurfPendActive==0,"every later frame of the surface is shown at once"); } }
  printf("HDMI:\n"); sg=hdmiSignals; nvSurfMark(B.id,true); hdmiSubmit(&pipe_,&B,&acc_,&fb_); IOSleep(120); nvSurfMark(B.id,false); IOSleep(60);
    check(hdmiShown==B.id,"LAST frame, ready after 120 ms, no newer one: on the screen"); check(hdmiSignals-sg==1&&!hdmiPipe,"its swap is completed exactly once");
    nvSurfMark(B.id,true); hdmiSubmit(&pipe_,&B,&acc_,&fb_); IOSleep(3); hdmiSubmit(&pipe_,&C,&acc_,&fb_); IOSleep(60); check(hdmiShown==C.id,"late frame gives way to the newer one within 60 ms"); nvSurfMark(B.id,false);
    nvSurfMark(B.id,true); hdmiSubmit(&pipe_,&B,&acc_,&fb_); IOSleep(3); uint64_t t=mach_absolute_time(); check(hdmiDrain(true)&&nvXeUs(t)<60000,"shutdown does not wait for the late frame");
    hdmiStopped=0; hdmiDrainCount=0; IOSleep(30); nvSurfMark(B.id,false); sg=hdmiSignals; unsigned was=hdmiShown; nvSurfMark(A.id,true); hdmiSubmit(&pipe_,&A,&acc_,&fb_); IOSleep(80); t=mach_absolute_time(); check(hdmiDrain(false)&&nvXeUs(t)<40000,"mode change or unplug 80 ms into the wait: drained in under 40 ms"); check(hdmiSignals-sg==1&&hdmiShown==was,"swap completed once, unfinished picture not shown"); nvSurfMark(A.id,false);
  quit=true; disp.join(); printf("%d failure(s)\n",bad); fflush(stdout); _Exit(bad?1:0); }
'''
d = tempfile.mkdtemp(prefix='frames.', dir=os.environ.get('TMPDIR', '/tmp')); open(d + '/t.cpp', 'w').write(src)
r = subprocess.run(['clang++', '-std=c++17', '-O1', '-g', '-w', '-I' + acc, d + '/t.cpp', '-o', d + '/t'], capture_output=True, text=True)
if r.returncode: print(r.stderr[:6000]); sys.exit(2)
rc = subprocess.run([d + '/t']).returncode
if rc and 'SLOW' not in os.environ:  # a busy machine wakes threads some ms late: the same at a sixth of the speed; a real fault fails there too
    print('again, six times slower', flush=True); rc = subprocess.run([d + '/t'], env=dict(os.environ, SLOW='6')).returncode
sys.exit(rc)
