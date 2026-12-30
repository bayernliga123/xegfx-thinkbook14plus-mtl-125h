#!/usr/bin/env python3
"""settle_test.py <tree>: the kext's own performTransaction and the first half of nvPresentFrame (up to the copy), with a
worker that still has the frame before on its way to the panel. A panel transaction may be complete on return only when the
worker is idle, whatever ended it; a queued one must not wait; HDMI never waits for the panel's worker. BREAK=1 takes the
wait out, BREAK=2 leaves it only where 0.9.26 had it (refused surfaces): the test must fail."""
import subprocess, sys, tempfile, os
root = os.path.abspath(sys.argv[1]); nv = open(root + '/XeGfxAccel/accel/nvrm-accel.cpp', encoding='utf-8').read(); brk = os.environ.get('BREAK', '0')
def seg(a, b): assert nv.count(a) == 1, a; i = nv.index(a); return nv[i:nv.index(b, i)]
settle = seg('static void nvPanelSettle(unsigned head)\n{', '\n}\n') + '\n}\n'
code = settle + seg('IOReturn NVDisplayPipe::performTransaction(IOAccelDisplayPipeTransaction2 *txn)\n{', '    struct NVRMVramRequest q;\n') + '    return kIOReturnSuccess;\n}\n'
if brk == '1': code = code.replace('if (head == 4 && xfAsyncAnyBusy()) xfAsyncDrain(false);', '')
if brk == '2': code = code.replace(' nvPanelSettle(head); return kIOReturnSuccess; }', ' return kIOReturnSuccess; }').replace('    nvPanelSettle(head);\n    if (!s && vm', '    if (s) nvPanelSettle(head);\n    if (!s && vm')
src = r'''
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#define NMX_XEGFX 1
typedef int IOReturn; typedef long long SInt64; typedef int SInt32; typedef volatile unsigned char xf_u8; typedef unsigned IOItemCount;
enum { kIOReturnSuccess=0,kIOReturnBadArgument=1,kIOReturnNotAttached,kIOReturnOverrun,kIOReturnUnsupported,kIOReturnNoMemory,kIOReturnVMError,kIOReturnBusy };
static SInt64 OSAddAtomic64(SInt64 d,volatile SInt64*a){ SInt64 o=*a; *a+=d; return o; } static SInt32 OSIncrementAtomic(SInt32*a){ return (*a)++; }
struct OSMeta{ const char*getClassName(){return "x";} };
struct OSObject{ virtual ~OSObject(){} OSMeta m; void release(){} void retain(){} OSMeta*getMetaClass(){return &m;} };
struct IOService:OSObject{ bool hdmi=false; void*metaCast(const char*n){ return hdmi&&!strcmp(n,"XeGfxHDMIFramebuffer")?this:nullptr; } };
struct IOMemoryDescriptor{}; struct IOMemoryMap{ unsigned long long getLength(){return 0;} uint64_t getVirtualAddress(){return 0;} };
struct IOSurface:OSObject{ unsigned fmt=0x42475241u,w=64,h=64,p=256; bool md=true; unsigned getSurfaceID(){return 7;} unsigned getWidth(){return w;} unsigned getHeight(){return h;} unsigned getBytesPerRow(){return p;} unsigned getPixelFormat(){return fmt;} IOMemoryDescriptor*getMemoryDescriptor(){ static IOMemoryDescriptor d; return md?&d:nullptr; } };
struct NVVidMemory{ unsigned long long fBytes=1<<20; void*fKva=nullptr; int fScanout=0; };
struct NVResource:OSObject{ alignas(8) unsigned char pad[0x100]={}; NVVidMemory*vm=nullptr; }; static NVVidMemory*nvres_vidmem(NVResource*r){return r->vm;}
#define OSDynamicCast(T,o) dynamic_cast<T*>(o)
struct IOAccelDisplayPipeTransaction2{ IOSurface*s=nullptr; OSObject*ro=nullptr; IOSurface*getPlaneIOSurface(int,int){return s;} OSObject*getPlaneResource(int,int){return ro;} };
struct NVDisplayPipe{ const void*map=nullptr; const void*iopMapSurface(unsigned,IOMemoryDescriptor*,unsigned long long){return map;} IOReturn performTransaction(IOAccelDisplayPipeTransaction2*); };
static IOService fb_; static unsigned head_=4;
struct NVAccel{ IOService*pipeFramebuffer(NVDisplayPipe*,unsigned*h){ *h=head_; return &fb_; } }; static NVAccel acc_; struct NVAccelRef{ NVAccel*p=&acc_; };
static int busy,drains; static bool xfAsyncAnyBusy(){return busy;} static void xfAsyncDrain(bool){ drains++; busy=0; }
static bool accept_,ready_=true; static bool nvXeFlip(...){return accept_;}
#define XEFLIP_TRY(a, fb, head, s, pipe, txn, origSid) nvXeFlip((a), (fb), (head), (s), (pipe), (txn), (origSid))
static bool nvAccelIopFlip(IOService*,unsigned,IOSurface*,void*){return false;}
static int gNvIop=1; static SInt64 gCntPipePerform,gCntIopEmpty,gCntIopSrcSurf,gCntIopOk,gCntIopOkHead[5],gHdmiDropped,gHdmiCopyUs; static uint32_t gDisplayModeEpoch,gSurfEnableEpoch,gXfSleeping,gXeHdmiOnline; static int gDisplayModeChanging,hdmiStopped; static uint64_t gDisplayModeChangeStartNs;
struct { xf_u8*bar=nullptr; } gXf; struct Mm{ unsigned long long getLength(){return 0;} uint64_t getVirtualAddress(){return 0;} }; static Mm*gXeMmio;
static int xf_pipe_on(xf_u8*,int){return 0;} static int xfPipeModeChangeStale(int,uint64_t,uint64_t,int){return 0;} static void nvXeAccelDidWake(...){} static uint64_t mach_absolute_time(){return 1;} static void absolutetime_to_nanoseconds(uint64_t a,uint64_t*n){*n=a;}
static bool hdmiFbOnline(IOService*){return true;} struct HdmiFrameStamp{bool taken,changing;}; static bool nvaccel_hdr(){return false;} static void hdmiStampNow(HdmiFrameStamp&,IOService*){} static bool hdmiStampFits(HdmiFrameStamp&,IOSurface*,IOService*){return true;} static bool hdmiSubmit(...){return true;} static bool hdmiSyncEnter(NVDisplayPipe*){return true;} static void hdmiSyncLeave(){}
#define HDMI_MODE_CHANGING() false
static IOSurface*nvXeScaleLookup(unsigned){return nullptr;} static uint32_t nvXeRefreshHeadFrameUs(IOService*,unsigned,bool){return 16667;} static unsigned xfHdmiWaitMs(uint32_t){return 37;}
static uint64_t nvXeUs(uint64_t){return 0;} static bool nvSurfWaitReady(unsigned,bool,unsigned){return ready_;} static bool nvAccelSurfCopyReady(IOSurface*,unsigned){return true;}
#define NV_IOP_FMT_BGRA 0x42475241u
#define NV_IOP_FMT_L10R 0x6c313072u
#define NVPIPE_CNT(v) (v)++
#define ALOG(...) do {} while (0)
#define NVIOP_FAIL(r, ...) return (r)
static IOReturn nvPresentFrame(NVDisplayPipe *pipe, NVAccel *a, IOService *fb, unsigned head, IOSurface *s, OSObject *ro, IOAccelDisplayPipeTransaction2 *txn);
''' + code + r'''
static int bad; static void run(const char*what,IOSurface*s,OSObject*ro,bool queued=false){ for(int b=1;b>=0;b--){ NVDisplayPipe p; IOAccelDisplayPipeTransaction2 t; t.s=s; t.ro=ro; busy=b; drains=0; const int r=p.performTransaction(&t);
  const int want=(b&&head_==4&&!queued)?1:0; const bool ok=drains==want; if(!ok) bad++; if(b||!ok) printf("%s %s: returns %d, waits for the worker %d time(s)%s\n",ok?"ok  ":"FAIL",what,r,drains,b?"":" although it is idle"); } }
int main(){ static unsigned px[4096]; IOSurface good,fmt,geo,pitch,nomd; fmt.fmt=1; geo.w=0; pitch.p=100; nomd.md=false; OSObject other; NVResource noVm,noMap,badPitch,over; NVVidMemory v0,v1; v1.fKva=px; v1.fBytes=1024; noMap.vm=&v0; badPitch.vm=over.vm=&v1;
  *(unsigned short*)((char*)(void*)&badPitch+0xb0)=64; *(unsigned short*)((char*)(void*)&badPitch+0xb2)=64; *(unsigned*)((char*)(void*)&badPitch+0xb8)=100;
  *(unsigned short*)((char*)(void*)&over+0xb0)=64; *(unsigned short*)((char*)(void*)&over+0xb2)=64; *(unsigned*)((char*)(void*)&over+0xb8)=256;
  accept_=true; run("queued by nvXeFlip",&good,nullptr,true); accept_=false;
  run("no picture at all",nullptr,nullptr); run("resource that is not ours",nullptr,&other); run("resource without memory",nullptr,&noVm); run("resource without a CPU mapping",nullptr,&noMap); run("resource, bad row pitch",nullptr,&badPitch); run("resource, larger than its memory",nullptr,&over);
  run("refused surface, wrong format",&fmt,nullptr); run("refused surface, no size",&geo,nullptr); run("refused surface, bad row pitch",&pitch,nullptr); run("refused surface, no memory",&nomd,nullptr); run("refused surface, no mapping",&good,nullptr); ready_=false; run("refused surface, GPU not finished",&good,nullptr); ready_=true;
  head_=3; fb_.hdmi=true; run("HDMI, no picture",nullptr,nullptr); run("HDMI, surface",&good,nullptr); run("HDMI, resource",nullptr,&other);
  printf(bad?"%d ways do not wait as they should\n":"every way to complete a panel transaction waits for the worker, HDMI never\n",bad); return bad!=0; }
'''
d = tempfile.mkdtemp(prefix='settle.', dir=os.environ.get('TMPDIR', '/tmp')); open(d + '/t.cpp', 'w').write(src)
r = subprocess.run(['clang++', '-std=c++17', '-O1', '-g', '-w', '-fsanitize=address,undefined', '-fno-sanitize=alignment', d + '/t.cpp', '-o', d + '/t'], capture_output=True, text=True)
if r.returncode: print(r.stderr[:4000]); sys.exit(2)
sys.exit(subprocess.run([d + '/t']).returncode)
