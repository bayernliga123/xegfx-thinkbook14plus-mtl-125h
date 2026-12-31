#!/usr/bin/env python3
"""marks_test.py [tree] [address|thread]: the kext's own surface marks (nvSurfMark, nvSurfWaitReady) with a made-up clock. Two overlapping
command buffers send PENDING twice and READY once, as the driver does; afterwards no frame of three surfaces may be lost."""
import os, subprocess, sys, tempfile
args = sys.argv[1:]
san = args.pop() if args and args[-1] in ('address', 'thread', 'none') else 'address'
root = os.path.abspath(args[0] if args else os.path.dirname(__file__) + '/..'); acc = root + '/XeGfxAccel/accel/'
nv = open(acc + 'nvrm-accel.cpp', encoding='utf-8').read()
a = 'static const unsigned kSurfGpuWaitMs'; b = 'static void nvDisplayModeWillChangeHook(void)'
assert nv.count(a) == 1; i = nv.index(a); marks = nv[i:nv.index(b, i)]
src = r'''#include <stdint.h>
#include <stdio.h>
#include <stdarg.h>
#include <string.h>
#include <functional>
#include <map>
#define NMX_XEGFX 1
typedef int SInt32; typedef long long SInt64; typedef void*event_t; typedef uint32_t xf_u32; typedef uint8_t xf_u8;
struct IOLock{}; static IOLock L_;
static uint64_t T=1000000000ull; static std::multimap<uint64_t,std::function<void()>> ev;
static void upto(uint64_t t){ while(!ev.empty()&&ev.begin()->first<=t){ auto f=ev.begin()->second; if(ev.begin()->first>T)T=ev.begin()->first; ev.erase(ev.begin()); f(); } if(t>T)T=t; }
static uint64_t mach_absolute_time(){return T;} static void absolutetime_to_nanoseconds(uint64_t a,uint64_t*n){*n=a;}
enum{kMicrosecondScale=1000,kMillisecondScale=1000000,THREAD_UNINT=0};
static void clock_interval_to_deadline(uint32_t i,uint32_t s,uint64_t*d){*d=T+(uint64_t)i*s;}
static IOLock*IOLockAlloc(){return &L_;} static void IOLockFree(IOLock*){} static void IOLockLock(IOLock*){} static void IOLockUnlock(IOLock*){} static void IOLockWakeup(IOLock*,event_t,bool){}
static void IOLockSleepDeadline(IOLock*,event_t,uint64_t d,int){ if(!ev.empty()&&ev.begin()->first<d) upto(ev.begin()->first); else upto(d); }
static bool OSCompareAndSwapPtr(void*a,void*b,void*volatile*p){ if(*p==a){*p=b;return true;} return false; }
static SInt64 OSAddAtomic64(SInt64 v,SInt64*p){SInt64 o=*p;*p+=v;return o;} static void IODelay(unsigned u){upto(T+u*1000ull);}
#define ALOG(...) do{}while(0)
#include "xeflip_core.h"
#include "xeflip_pipe.h"
#include "xeflip_foreign_sync.h"
struct IOSurface { uint32_t getLockSeed(){return 0;} uint32_t getUnlockSeed(){return 0;} };
static uint32_t gSurfEnableEpoch;
static int gSurfGpuOn=1,gDisplayModeChanging; static uint32_t gXfSleeping,gDisplayModeEpoch; static struct{int hasNext,stop;}gXfAs;
static SInt64 gCntSurfMarks,gCntSurfWaits,gCntSurfTimeouts,gCntSurfPend,gCntSurfReady,gCntSurfReadyLate,gHdmiDropped; static SInt32 gSurfLateLogged,gSurfToLogged;
static bool nvSurfGpuIsOn(){return gSurfGpuOn;} static bool hdmiGiveWay(){return false;} static uint32_t nvXeHeadFrameUs(unsigned){return 11111;}
static volatile xf_u8*gXfPollBar; static int gXfPollPipe;
static void nvSurfWaitMaxUpdate(uint64_t){} static void nvSurfToNote(unsigned){}
static bool nvSurfWaitReady(unsigned int id, bool hdmi = false, unsigned hdmiWaitMs = 70u);
''' + marks + r'''
int main(){
  // one mark on surface 1 gets no READY (two command buffers overlap: PENDING twice, READY once)
  nvSurfMark(1,true,7); nvSurfMark(1,true,7); upto(T+5000000); nvSurfMark(1,false,7);
  int lost=0,total=0; uint64_t t0=T; uint64_t waited=0; int lastBad=-1;
  for(int burst=0;burst<20;burst++){                 // 20 animations of 31 frames, 2 s apart, three surfaces, GPU takes 4 ms
    for(int f=0;f<31;f++){ const unsigned id=1+(burst+f)%3; const bool last=f==30; total++;
      nvSurfMark(id,true,7); ev.emplace(T+4000000,[id]{nvSurfMark(id,false,7);});
      upto(T+1000000); gXfAs.hasNext=!last; const uint64_t a=T; if(!nvSurfWaitReady(id)){lost++;lastBad=burst;} waited+=T-a; upto(T+11111000); }
    upto(T+2000000000ull); }
  printf("%d of %d frames never shown, last loss in animation %d of 20, waits %llu ms, over %llu s\n",lost,total,lastBad+1,(unsigned long long)waited/1000000,(unsigned long long)(T-t0)/1000000000ull);
  return lost?1:0;
}
'''
flags = {'none': [], 'address': ['-fsanitize=address,undefined'], 'thread': ['-fsanitize=thread']}
output = os.path.join(os.path.dirname(root), 'out')
os.makedirs(output, exist_ok=True)
with tempfile.TemporaryDirectory(prefix='marks.', dir=output) as d:
    with open(d + '/t.cpp', 'w') as f:
        f.write(src)
    subprocess.run(['clang++', '-std=c++17', '-O1', '-g', *flags[san], '-I' + acc,
                    d + '/t.cpp', '-o', d + '/t'], check=True, env=dict(os.environ, TMPDIR=d))
    sys.exit(subprocess.run([d + '/t']).returncode)
