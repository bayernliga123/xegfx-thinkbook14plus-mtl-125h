# nvXeLiftFrame of the given tree with a battery limit set by the user: python3 -I lift_limit_test.py <tree>
import re,subprocess,sys,os,tempfile
A=os.path.abspath(sys.argv[1])+'/XeGfxAccel/accel/'; s=open(A+'xeflip_glue.inc').read()
i=s.index('static void nvXeLiftFrame(unsigned d, uint64_t gpuUs, uint64_t cpuUs, bool missed, uint32_t frameUs)\n{'); fn=s[i:s.index('\n}\n',i)+3]
c=r'''#include <stdio.h>
#include <stdint.h>
#include "%sxeflip_autogt.h"
#include "%sxeflip_lift.h"
struct IOLock{} lk; static IOLock*nvXeGtLock(){return &lk;} static int held,floorCalls,badCalls; static void IOLockLock(IOLock*){held++;} static void IOLockUnlock(IOLock*){held--;}
typedef int64_t SInt64; static SInt64 gCntXeCpuLift; static void OSAddAtomic64(SInt64 n,SInt64*p){*p+=n;} static void nvXeCpuFloorOnFlip(){floorCalls++; badCalls+=held!=0;}
static uint64_t now=1; static uint64_t mach_absolute_time(){return now;} static void absolutetime_to_nanoseconds(uint64_t a,uint64_t*n){*n=a;}
static int gXeAutoGtBoost=1,gXeAutoGtHighMhz=2200,gXeAutoGtBattMaxMhz=1500,gXeGtDesiredMhz=1050,gXeOnAC=0,gXeCpuFloorMhz=3000; static xf_lift gXeLift[2],gXeCpuLift[2]; static void nvXeGtScheduleApply(){}
%s
static int top(int lim){ gXeAutoGtBattMaxMhz=lim; xf_lift_reset(&gXeLift[1]); int m=0; for(int i=0;i<320;i++){ now+=16667000; nvXeLiftFrame(1,14000,0,true,16667); if(gXeLift[1].mhz>m)m=gXeLift[1].mhz; } return m; }
int main(){ int a=top(1500),b=top(1200),c=top(0); int none=floorCalls; gXeAutoGtBoost=0; for(int ac=0;ac<2;ac++){ gXeOnAC=ac; xf_lift_reset(&gXeCpuLift[0]); for(int i=0;i<64;i++){ now+=16667000; nvXeLiftFrame(0,1000,5000,true,11111); } }
 int ok=a>1500&&b<=1200&&c==0&&none==0&&badCalls==0&&gCntXeCpuLift==2*33&&floorCalls==3*2*33; printf("%%s default limit: raised to %%d; user's limit 1200: %%d; 0: %%d; CPU floor asked for %%lld late frames, on mains too and without GPU boost\n",ok?"PASS":"FAIL",a,b,c,(long long)gCntXeCpuLift); return !ok; }
'''%(A,A,fn)
d=tempfile.mkdtemp(); open(d+'/a.cpp','w').write(c)
subprocess.check_call(['clang++','-std=c++17','-Wno-unused-function',d+'/a.cpp','-o',d+'/a']); sys.exit(subprocess.call([d+'/a']))
