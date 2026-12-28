#!/usr/bin/env python3
from pathlib import Path
import subprocess, sys

ACCEL = Path(__file__).resolve().parent.parent.joinpath('XeGfxAccel/accel/nvrm-accel.cpp').read_text()
AGDC = (Path(__file__).resolve().parents[1] / 'XeGfxAGDC/nvrm-agdc.cpp').read_text()

def section(src, a, b):
    i = src.index(a)
    return src[i:src.index(b, i)]

pick = section(ACCEL, '        const bool external = newService', '\n#endif')
walk = section(ACCEL, '        const unsigned xeOrder', '\n            unsigned b = fDM->getFramebufferCount();')
fallback = section(ACCEL, '        if (ret != kIOReturnSuccess && fb == fFBs[4])', '\n#endif')
agdc_filter = section(AGDC, '        if (f->metaCast("XeGfxHDMIFramebuffer"))', '\n#endif')

code = r"""
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>
#define ALOG(...) ((void)0)
#define OSSafeReleaseNULL(x) do { (x) = nullptr; } while (0)
void reportPipeGates(const char*){}
struct DM{
 unsigned count=0,will=0,did=0;
 unsigned getFramebufferCount(){return count;}
 void display_mode_will_change(int){++will;}
 void display_mode_did_change(int){assert(will==did+1);++did;}
} machine,*fDM=&machine;
#define NMX_XEGFX 1
#define AGDC_FB_CLASS "IONDRVFramebuffer"
#define OSDynamicCast(t,p) (p)
struct OSObj { bool v; };
static OSObj gTrue{true}, gFalse{false};
static OSObj *const kOSBooleanTrue = &gTrue;
struct IOFramebuffer {
 const char *cls = "IONDRVFramebuffer";
 bool ext = false;
 bool ready = true, online = true;
 IOFramebuffer *parent = nullptr;
 bool getWorkLoop(){return ready;}
 bool metaCast(const char *s){return strcmp(cls, s) == 0;}
 IOFramebuffer *getProvider(){return parent;}
 OSObj *getProperty(const char* key){
   if(!strcmp(key,"XIFBOnline")) return online ? &gTrue : &gFalse;
   return ext ? &gTrue : &gFalse;
 }
 OSObj *copyProperty(const char* key){ return getProperty(key); }
};
using IOService = IOFramebuffer;
using OSObject = OSObj;
IOService gpu{"IOPCIDevice", false, true, true, nullptr};
IOService panel{"IONDRVFramebuffer", false, true, true, &gpu};
IOService hdmi{"XeGfxHDMIFramebuffer", true, true, false, &gpu}; // starts OFFLINE at boot!
IOService other{"IOFramebuffer", false, true, true, &gpu};
IOService *fFBs[5]={};
unsigned gNvHeadsPiped=0,fFBRegistered=0,order[2],n=0;
bool gNvIgpu=true;

bool publish(IOService *newService,unsigned idx,bool num=true){
""" + pick + r"""
 if(!fFBs[idx]) fFBs[idx]=newService;
 return true;
}
""" + section(ACCEL, '    static bool controllerReady', '\n#endif') + section(ACCEL, '    bool deliverModeChange()', '    void reportPipeGates') + r"""
void walk(){
#ifdef NMX_XEGFX
""" + walk + r"""
 assert(n<2);
 order[n++]=i;
 gNvHeadsPiped|=1u<<i;
 fFBRegistered=gNvHeadsPiped;
 }
}
int describeBootFramebuffer(IOFramebuffer*,int){return 3;}
int scanout(IOService *fb,int ret){
 int r=0,kIOReturnSuccess=0;
""" + fallback + r"""
 return ret;
}
bool agdcEligible(IOService *f, int ix, IOService *pci) {
 for (int once = 0; once < 1; once++) {
""" + agdc_filter + r"""
  return true;
 }
 return false;
}
int main(){
 // 1. AGDC scan accepts persistent HDMI FB in slot 1 EVEN WHEN OFFLINE at boot, rejects wrong idx/gpu/class
 assert(agdcEligible(&panel, 0, &gpu));
 assert(agdcEligible(&hdmi, 1, &gpu)); // offline at boot -> STILL in slot 1 (n=2)!
 hdmi.online = true; assert(agdcEligible(&hdmi, 1, &gpu));
 hdmi.online = false;
 assert(!agdcEligible(&hdmi, 0, &gpu));
 assert(!agdcEligible(&hdmi, 1, &other));
 assert(!agdcEligible(&other, 1, &gpu));
 hdmi.ext = false; assert(!agdcEligible(&hdmi, 1, &gpu)); hdmi.ext = true;

 // 2. Accel publish / 25G342 controllerReady guard / offline persistent HDMI registration
 publish(&hdmi,0); publish(&hdmi,1,false); assert(!fFBs[3] && !fFBs[4]);
 publish(&hdmi,1); walk(); assert(!n); // panel not published yet
 panel.ready = hdmi.ready = false;
 publish(&panel,0); walk(); assert(!n && !canNotify(0)); // 25G342 guard blocks unready controller!
 panel.ready = true; walk(); assert(n==1 && canNotify(1) && !canNotify(2));
 machine.count = 1; assert(deliverModeChange() && machine.did==1);
 machine.count = 2; assert(!deliverModeChange() && machine.will==1);
 // HDMI becomes controllerReady while still OFFLINE -> gets DisplayPipe 1 at boot!
 hdmi.ready = true; hdmi.online = false;
 panel.ready = false; walk(); assert(n==1 && !canNotify(1)); // panel unready blocks walk
 panel.ready = true; walk(); walk(); // idempotent duplicate walk
 assert(n==2 && order[0]==4 && order[1]==3 && canNotify(2) && !canNotify(1));
 assert(deliverModeChange() && machine.did==2);
 // Controller loss blocks deliverModeChange (25G342 panic prevention)
 hdmi.ready = false; assert(!deliverModeChange() && machine.will==2); hdmi.ready = true;
 panel.ready = false; assert(!deliverModeChange() && machine.will==2); panel.ready = true;
 assert(!canNotify(3));
 // Scanout fallback isolation: only panel falls back to describeBootFramebuffer
 assert(scanout(&hdmi,-1)==-1 && scanout(&panel,-1)==3 && scanout(&hdmi,0)==0);
 printf("PASS: test_heads_r45 (AGDC scan offline/online + Accel 25G342 guard + ordering + scanout isolation)\n");
 return 0;
}
"""

# Verify F3 invariants directly on nvrm-accel.cpp source:
# gDisplayModeEpoch check MUST appear after `while (i < 32` and before `if (i == 32) break;`
wait_fn = section(ACCEL, 'static bool nvSurfWaitReady(unsigned int id, bool hdmi, unsigned hdmiWaitMs)\n{', 'static void nvDisplayModeWillChangeHook(void)\n{')
loop_part = wait_fn[wait_fn.index('for (;;)'):]
pos_epoch = loop_part.index('gDisplayModeEpoch')
pos_break = loop_part.index('if (i == 32)')
assert pos_epoch < pos_break, "F3 regression: gDisplayModeEpoch check must precede `if (i == 32)` exit"
assert 'nvSurfWasPurgedLocked' in loop_part[pos_break:], "P1-8 regression: purged (id, startSeq) check missing on `i == 32` exit"
hook_fn = section(ACCEL, 'static void nvDisplayModeWillChangeHook(void)\n{', 'static void nvDisplayModeDidChangeHook(void)\n{')
assert 'gDisplayModeEpoch' in hook_fn and 'hdmiDrain(false)' in hook_fn, "F3/P1 regression in nvDisplayModeWillChangeHook"

out = Path(__import__('tempfile').mkdtemp()) / 'test_heads_r45'
subprocess.run(['clang++','-x','c++','-std=c++17','-O2','-g','-Wall','-Wno-unused-variable','-Werror',
                '-fsanitize=address,undefined','-fno-omit-frame-pointer','-',
                '-o',str(out)], input=code, text=True, check=True)
subprocess.run([str(out)], check=True)
