#!/bin/bash
# test_fbmove.sh [xg_kext.cpp]: runs xg_fbmove_stage4 cut from the source with PCI memory decoding off, then asks the
# wake code of XeGfxIntelFB which surface it would scan out after the panel's plane was turned off.
set -euo pipefail
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
ROOT=$(cd "$(dirname "$0")/.." && pwd); FB=$ROOT/kexts/XeGfxIntelFB; set -- "${1:-$ROOT/shim/src/xnu/xg_kext.cpp}"
{ cat <<'C'
#include <cstdint>
#include <cstdio>
#include <cstring>
#include "DisplayWakeLogic.hpp"
#define IOLog(...) ((void)0)
#undef ENODEV
#define ENODEV 19
typedef volatile unsigned char u8v; typedef unsigned char u8;
enum { kIOPCIConfigCommand=4, kIOPCICommandMemorySpace=2, kIOPCIConfigBaseAddress0=0x10, kIOMapInhibitCache=0, FBR_APPLY=1, FBR_RECLAIM=2,
 FBR_MOVED=1, FBR_NOT_NEEDED=0, FBR_PIPE_OFF=-1, FBR_PLANE_OFF=-2, FBR_PTE_INVALID=-3, FBR_BAD_SIZE=-4 };
struct fbr_result { int status; unsigned old_surf,new_surf,pages; unsigned long long size; unsigned reclaimed; };
struct IOMemoryMap { size_t getLength(){return 0;} uintptr_t getVirtualAddress(){return 0;} void release(){} };
static bool gProp;
struct IOPCIDevice { unsigned short configRead16(int){return 0;} void release(){} IOMemoryMap *mapDeviceMemoryWithRegister(int,int){return nullptr;}
 void setProperty(const char *k,const char *){ if(!strcmp(k,"xegfx-fbmove")) gProp=true; } } gDev;
static IOPCIDevice *xg_find_igpu(){return &gDev;}
static void fbr_run(volatile u8*,int,fbr_result*){}
#define OSSafeReleaseNULL(x) do{ if(x)(x)->release(); (x)=nullptr; }while(0)
C
/usr/bin/grep '^#define XG_FBMOVE' "$1"
/usr/bin/awk '/^xg_fbmove_stage4\(void\)/{print "static int";p=1} p{print} p&&/^}/{exit}' "$1"
cat <<'C'
int main(){ int rc=xg_fbmove_stage4(); unsigned s=XifbWake::choosePlane1AWakeSurf(0,0xFF000000u,gProp);
 printf("rc=%d property=%d wake surface=0x%x (framebuffer is at 0xff000000)\n",rc,gProp,s);
 bool ok = rc<0 && !gProp && s==0xFF000000u; puts(ok?"PASS":"FAIL"); return !ok; }
C
} > "$T/t.cpp"
xcrun clang++ -std=c++17 -w -I"$FB" -o "$T/t" "$T/t.cpp"; "$T/t"
