#!/usr/bin/env python3
"""vblank_test.py <tree>: the kext's own nvXeWaitVblank with a made-up clock and scanline, 24 to 240 Hz, from every part of the
frame, with sleeps that take up to 1 ms longer. It must reach the vblank, and give up on a pipe that stands still. BREAK=1
puts the fixed 25 ms of 0.9.26 back: the test must fail. Then the copied-frame path itself, with the kext's own lines up to the
wait and its own nvXeRefreshHeadFrameUs: the panel drops from 144 or 240 to 60 Hz with no mode change while every frame is refused
before the flip, so only that path can read the new rate. BREAK=2 takes the read away: the test must fail."""
import subprocess, sys, tempfile, os
root = os.path.abspath(sys.argv[1]); acc = root + '/XeGfxAccel/accel/'; nv = open(acc + 'nvrm-accel.cpp', encoding='utf-8').read()
a = 'static bool nvXeWaitVblank(IOPCIDevice *pci, unsigned h)\n{'; assert nv.count(a) == 1; i = nv.index(a); code = nv[i:nv.index('\n}\n', i) + 3]
if os.environ.get('BREAK') == '1':
    lim = 'nvXeHeadFrameUs(4u) * 9ull / 4ull'; assert code.count(lim) == 1; code = code.replace(lim, '25000ull')
glue = open(acc + 'xeflip_glue.inc', encoding='utf-8').read()
a = 'static uint32_t nvXeRefreshHeadFrameUs(IOService *fb, unsigned head, bool publishNow)\n{'; assert glue.count(a) == 1; i = glue.index(a); refresh = glue[i:glue.index('\n}\n', i) + 3]
a = '} else if (head == 4 && gIopVblSync) {\n'; assert nv.count(a) == 1; i = nv.index(a) + len(a); j = nv.index('nvXeWaitVblank(a->fPCI, h)', i); path = nv[i:nv.index('\n', j) + 1]
if os.environ.get('BREAK') == '2':
    line = '(void)nvXeRefreshHeadFrameUs(fb, 4u, false);'; assert path.count(line) == 1; path = path.replace(line, '')
code = code.replace('volatile uint32_t *dsl = ', 'Dsl dsl = ')
src = r"""
#include <cstdint>
#include <cstdio>
#include <vector>
#include "xeflip_core.h"
static uint64_t T=1000000000ull, period; static unsigned vis, tot, seed=1; static bool dead;
static unsigned lineNow(){ return dead?5:(unsigned)((T%period)*tot/period); }
struct Dsl{ Dsl(volatile uint32_t*){} unsigned operator*(){ T+=300; return lineNow(); } };
static uint64_t mach_absolute_time(){return T;} static uint64_t nvXeUs(uint64_t t0){return (T-t0)/1000;}
static void IODelay(unsigned u){T+=u*1000ull;} static void IOSleep(unsigned m){ seed=seed*1103515245u+12345u; T+=m*1000000ull+(seed>>16)%1000000u; }
static uint32_t bar[0x80000/4]; struct IOMemoryMap{ unsigned long long getLength(){return 0x80000;} uint64_t getVirtualAddress(){return (uint64_t)bar;} }; static IOMemoryMap mm,*gXeMmio;
struct IOPCIDevice{ IOMemoryMap*mapDeviceMemoryWithRegister(int,int){return &mm;} }; enum{kIOPCIConfigBaseAddress0,kIOMapInhibitCache};
static int gIopVblPipe=-1,gIopVblWaitUs; static const unsigned kNvMaxFB=5; static uint32_t gXeHeadFrameUs[kNvMaxFB]; static uint32_t nvXeHeadFrameUs(unsigned){return gXeHeadFrameUs[4]?gXeHeadFrameUs[4]:(uint32_t)(period/1000);}   // 0: the rate is known
#define ALOG(...) do{}while(0)
""" + code + r"""
struct IOService{}; static uint64_t nvAccelFlipWaitUsEx(IOService*,bool*has){ *has=true; return period*5/4000; }   // NVRMFlipWaitUs: 1.25 refreshes
struct NVAccel{ IOPCIDevice*fPCI; static NVAccel*retainLive(){return nullptr;} void release(){} }; static void nvXeRecomputeActiveFrameUs(NVAccel*){}
static struct xf_rate gXfRate;
""" + refresh + r"""
static long long gCntIopVblHit,gCntIopVblMiss; static void OSAddAtomic64(int n,long long*c){*c+=n;} static void nvXeIopCapture(volatile unsigned*,unsigned,unsigned,unsigned,int){}
static void copiedFrame(IOService*fb,NVAccel*a,unsigned h){ volatile unsigned*d=nullptr; unsigned dpr=0,w=0;
""" + path + r"""
}
static int rateFalls(){ IOPCIDevice pci; NVAccel a{&pci}; IOService fb; int bad=0; const unsigned h=1600; for(unsigned from:{144u,240u}){
    for(uint32_t&r:bar) r=0; vis=h; tot=h+h/20; bar[0x70008/4]=0x80000000u; bar[0x6000C/4]=((tot-1)<<16)|(h-1); dead=false;
    period=1000000000ull/from; nvXeRefreshHeadFrameUs(&fb,4u,false); period=1000000000ull/60; gCntIopVblMiss=0; int late=0;
    for(int k=0;k<2000;k++){ T=(T/period+1)*period+period*k/2000; copiedFrame(&fb,&a,h); if(lineNow()<h) late++; }
    if(late||gCntIopVblMiss) bad++; printf("%s %u -> 60 Hz, every frame refused before the flip: %d of 2000 copies outside the vblank\n",late||gCntIopVblMiss?"FAIL":"ok  ",from,late); }
  return bad; }
int main(){ IOPCIDevice pci; int bad=0; for(unsigned pipe=0;pipe<2;pipe++) for(unsigned h:{1080u,1600u,2160u}) for(unsigned hz:{24u,30u,40u,48u,60u,90u,120u,144u,240u}){
    for(uint32_t&r:bar) r=0; vis=h; tot=h+h/20; period=1000000000ull/hz; bar[(0x70008+pipe*0x1000)/4]=0x80000000u; bar[(0x6000C+pipe*0x1000)/4]=((tot-1)<<16)|(h-1); dead=false;
    int miss=0,worst=0; for(int k=0;k<2000;k++){ T=(T/period+1)*period+period*k/2000; if(!nvXeWaitVblank(&pci,h)||lineNow()<h) miss++; if(gIopVblWaitUs>worst) worst=gIopVblWaitUs; }
    dead=true; const uint64_t t=T; const bool r=nvXeWaitVblank(&pci,h); const int gave=(int)((T-t)/1000); if(miss||r||gave>(int)(period/1000)*3) bad++;
    if(miss||r||!pipe&&h==1600) printf("%s %u Hz, %u lines: %d of 2000 waits missed the vblank, longest %d us; a pipe that stands still: given up after %d us\n",miss||r?"FAIL":"ok  ",hz,h,miss,worst,gave); }
  gXeHeadFrameUs[4]=0; bad+=rateFalls(); printf("%d cases wrong\n",bad); return bad!=0; }
"""
d = tempfile.mkdtemp(prefix='vblank.', dir=os.environ.get('TMPDIR', '/tmp')); open(d + '/t.cpp', 'w').write(src)
r = subprocess.run(['clang++', '-std=c++17', '-O1', '-g', '-w', '-fsanitize=address,undefined', '-I' + acc, d + '/t.cpp', '-o', d + '/t'], capture_output=True, text=True)
if r.returncode: print(r.stderr[:4000]); sys.exit(2)
sys.exit(subprocess.run([d + '/t']).returncode)
