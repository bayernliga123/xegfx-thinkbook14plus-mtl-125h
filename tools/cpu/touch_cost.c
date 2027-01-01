// touch_cost.c: where the cost of a first touch goes: trap + vm_fault without zeroing (second mapping of the same pages), zero fill, 2 MB pages, raw bandwidth
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/qos.h>
#include <pthread/qos.h>
#include <time.h>
#include <unistd.h>
#include <signal.h>
#include <setjmp.h>
#include <cpuid.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <mach/vm_statistics.h>
static double now(void){ return clock_gettime_nsec_np(CLOCK_UPTIME_RAW)/1e3; }
static char kind(void){ unsigned a,b,c,d; __cpuid_count(0x1a,0,a,b,c,d); return (a>>24)==0x40?'P':(a>>24)==0x20?'E':'?'; }
#define MB (1u<<20)
#define EACH(p,n,s) for (size_t i=0;i<(n);i+=(s)) ((volatile char*)(p))[i]=1
static sigjmp_buf jb; static void on(int s){ (void)s; siglongjmp(jb,1); }
int main(void){
  pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE,0); size_t n=128*MB, pg=n/4096; double best[9]; for(int i=0;i<9;i++) best[i]=1e9; char k0=0,k1=0;
  #define T(i,d,e) do{ double t=now(); e; t=(now()-t)/(d); if(t<best[i]) best[i]=t; }while(0)
  for(int r=0;r<6;r++){ k0=kind();
    char *p=mmap(0,n,PROT_READ|PROT_WRITE,MAP_ANON|MAP_PRIVATE,-1,0); T(0,pg,EACH(p,n,4096)); T(1,pg,memset(p,1,n));
    mach_vm_address_t q=0; vm_prot_t c,m; mach_vm_remap(mach_task_self(),&q,n,0,VM_FLAGS_ANYWHERE,mach_task_self(),(mach_vm_address_t)p,FALSE,&c,&m,VM_INHERIT_NONE);
    T(2,pg,for(size_t i=0;i<n;i+=4096) (void)((volatile char*)q)[i]); mach_vm_deallocate(mach_task_self(),q,n);
    T(3,pg,munmap(p,n));
    p=mmap(0,n,PROT_READ|PROT_WRITE,MAP_ANON|MAP_PRIVATE,-1,0); T(4,pg,for(size_t i=0;i<n;i+=4096) (void)((volatile char*)p)[i]); munmap(p,n);
    p=mmap(0,n,PROT_READ|PROT_WRITE,MAP_ANON|MAP_PRIVATE,VM_FLAGS_SUPERPAGE_SIZE_2MB,0); if(p!=MAP_FAILED){ T(5,pg,EACH(p,n,4096)); munmap(p,n); }
    T(6,200000,for(int i=0;i<200000;i++) getppid());
    p=mmap(0,4096,PROT_READ,MAP_ANON|MAP_PRIVATE,-1,0); signal(SIGBUS,on); signal(SIGSEGV,on); T(7,20000,for(int i=0;i<20000;i++) if(!sigsetjmp(jb,1)) *(volatile char*)p=1); munmap(p,4096);
    k1=kind(); }
  printf("cores %c %c | first write %.2f us, of it: fault without zeroing %.2f, memset 4 KB warm %.2f | first read %.2f | 2 MB pages %.2f per 4 KB | munmap %.2f | system call %.2f | signal %.2f\n",
    k0,k1,best[0],best[2],best[1],best[4],best[5]<1e8?best[5]:0,best[3],best[6],best[7]); }
