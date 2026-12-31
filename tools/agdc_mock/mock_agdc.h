// Just enough of IOKit to run kexts/XeGfxAGDC/nvrm-agdc.cpp as an ordinary process. Used by tools/test_agdc_life.cpp only.
#pragma once
#include <assert.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <errno.h>
#include <functional>
#include <map>
#include <string>
#include <vector>
#include <mach/kern_return.h>
#include <mach/kmod.h>
#undef KMOD_EXPLICIT_DECL
#define KMOD_EXPLICIT_DECL(...)
#define APPLE_KEXT_OVERRIDE override
#define FAIL(...) do { printf("  "); printf(__VA_ARGS__); printf("\n"); fflush(stdout); _Exit(1); } while (0)
typedef int32_t SInt32; typedef uint32_t UInt32; typedef int64_t SInt64;
typedef kern_return_t IOReturn; typedef uint32_t IOOptionBits;
enum : IOReturn { kIOReturnSuccess = 0, kIOReturnBadArgument = (IOReturn)0xe00002c2, kIOReturnUnsupported = (IOReturn)0xe00002c7, kIOReturnNotFound = (IOReturn)0xe00002f0 };
enum { kIOServiceRequired = 1, kIOServiceSynchronous = 2, kSecondScale = 1000000000 };
extern int gLive;                     // objects of the driver's own classes that still exist (OSKext refuses to unload then)
extern std::function<void(const char *)> gAt;   // called at named points: other threads get their turn there

struct OSObject {
    int refs = 1; virtual ~OSObject() {}
    virtual void free() { delete this; }
    void retain() { if (refs <= 0) FAIL("retain after free"); ++refs; }
    void release() { if (refs <= 0) FAIL("release after free"); if (--refs == 0) free(); }
};
#define OSSafeReleaseNULL(p) do { if (p) (p)->release(); (p) = nullptr; } while (0)
#define OSDynamicCast(t, o) (dynamic_cast<t *>(o))
#define OSTypeAlloc(t) (++gLive, new t)
#define OSDeclareDefaultStructors(c)
#define OSDefineMetaClassAndStructors(c, s)
struct OSBoolean : OSObject { void free() override { refs = 1; } };
extern OSBoolean *kOSBooleanTrue;
struct OSNumber : OSObject { uint32_t v = 0; uint32_t unsigned32BitValue() { return v; } };
struct OSData : OSObject { std::string b; unsigned getLength() { return (unsigned)b.size(); } const void *getBytesNoCopy() { return b.data(); } };
struct OSSymbol : OSObject { std::string s; static const OSSymbol *withCStringNoCopy(const char *c) { auto *x = new OSSymbol; x->s = c; return x; } void release() const { const_cast<OSSymbol *>(this)->OSObject::release(); } };
struct OSMetaClass { static unsigned size; unsigned getClassSize() const { return size; } static const OSMetaClass *getMetaClassWithName(const OSSymbol *) { static OSMetaClass m; return size ? &m : nullptr; } };
struct OSDictionary : OSObject { std::string cls; };
struct IOService;
struct OSIterator : OSObject { std::vector<IOService *> v; size_t i = 0; OSObject *getNextObject(); void free() override; };
struct SvcState { std::map<std::string, std::string> str; std::map<std::string, OSObject *> props; std::string cls; IOService *provider = nullptr; uint64_t id = 0; };
struct IOUserClient;
struct IOService : OSObject {
    SvcState *m = new SvcState; bool dead = false;
    void alive() { if (dead) FAIL("use of a freed service"); }
    void free() override { if (m->cls.empty()) --gLive; m->str.clear(); m->provider = nullptr; dead = true; }   // stays mapped, so that a later use is seen
    virtual bool init(OSDictionary *) { return true; }
    virtual bool start(IOService *) { return true; }
    virtual void stop(IOService *) {}
    virtual bool terminate(IOOptionBits = 0) { return true; }
    virtual IOReturn message(UInt32, IOService *, void * = nullptr) { return 0; }
    virtual IOReturn newUserClient(unsigned, void *, UInt32, OSDictionary *, IOUserClient **) { return 0; }
    bool attach(IOService *) { return true; }
    void detach(IOService *) {}
    const char *getName() { alive(); return "mock"; }
    IOService *getProvider() { alive(); return m->provider; }
    uint64_t getRegistryEntryID() { alive(); return m->id; }
    bool metaCast(const char *c) { alive(); return m->cls == c; }
    OSObject *getProperty(const char *k) { alive(); auto i = m->props.find(k); return i == m->props.end() ? nullptr : i->second; }
    OSObject *copyProperty(const char *k) { OSObject *o = getProperty(k); if (o) o->retain(); return o; }
    void setProperty(const char *k, const char *v) { m->str[k] = v; }
    static OSDictionary *serviceMatching(const char *c) { auto *d = new OSDictionary; d->cls = c; return d; }
    static OSIterator *getMatchingServices(OSDictionary *);
};

struct IOUserClient : IOService {};
struct IORegistryEntry : IOService { static IORegistryEntry *fromPath(const char *, void *) { return nullptr; } };
extern void *gIODTPlane;

extern std::function<void()> gUnlocked;   // somebody else gets in after a lock was given back
struct IOLock { bool held = false, freed = false; };
extern int gLocks;
inline IOLock *IOLockAlloc() { ++gLocks; return new IOLock; }
inline void IOLockFree(IOLock *l) { if (l->held) FAIL("lock freed while it is held"); if (l->freed) FAIL("lock freed twice"); l->freed = true; --gLocks; }
inline void IOLockLock(IOLock *l) { if (l->freed) FAIL("freed lock taken"); if (l->held) FAIL("lock taken twice"); l->held = true; }
inline void IOLockUnlock(IOLock *l) { if (l->freed) FAIL("freed lock released"); l->held = false; if (gUnlocked) { auto f = gUnlocked; gUnlocked = nullptr; f(); gUnlocked = f; } }

typedef void *thread_call_param_t; typedef void (*thread_call_func_t)(thread_call_param_t, thread_call_param_t);
struct thread_call { thread_call_func_t f; bool pending; int running; bool freed; }; typedef thread_call *thread_call_t;
// Return values as in xnu osfmk/kern/thread_call.c: enter and cancel tell whether the call was pending.
inline thread_call_t thread_call_allocate(thread_call_func_t f, void *) { return new thread_call{f, false, 0, false}; }
inline int thread_call_enter(thread_call_t c) { if (c->freed) FAIL("freed thread call entered"); bool p = c->pending; c->pending = true; return p; }
inline int thread_call_cancel(thread_call_t c) { bool p = c->pending; c->pending = false; return p; }
inline int thread_call_free(thread_call_t c) { if (c->pending) return 0; c->freed = true; return 1; }

void IOLog(const char *, ...); void IOSleep(unsigned);
inline void clock_get_uptime(uint64_t *t) { static uint64_t n; *t = n += 2000000000ull; }
inline void nanoseconds_to_absolutetime(uint64_t n, uint64_t *t) { *t = n; }
inline SInt64 OSAddAtomic64(SInt64 a, volatile SInt64 *p) { SInt64 o = *p; *p = o + a; return o; }
inline UInt32 OSBitOrAtomic(UInt32 a, volatile UInt32 *p) { UInt32 o = *p; *p = o | a; return o; }
inline SInt32 OSIncrementAtomic(volatile SInt32 *p) { return (*p)++; }
inline SInt32 OSDecrementAtomic(volatile SInt32 *p) { return (*p)--; }
inline unsigned kauth_getuid() { return 88; }
extern bool gAutoarm; inline bool PE_parse_boot_argn(const char *n, void *v, int) { if (!gAutoarm || strcmp(n, "nvaccel_autoarm")) return false; *(int *)v = 1; return true; }
extern char mockVersion[128];
#define version mockVersion

struct sysctl_oid { const char *oid_name; }; struct sysctl_req { int newval; void *newptr; };
#define SYSCTL_HANDLER_ARGS (struct sysctl_oid *oidp, void *arg1, int arg2, struct sysctl_req *req)
inline int sysctl_handle_int(sysctl_oid *, int *v, int, sysctl_req *r) { if (r->newptr) *v = r->newval; return 0; }
#define MOID2(p, n) static sysctl_oid sysctl_##p##_##n = { #n };
#define MOID(p, n) MOID2(p, n)
#define SYSCTL_PROC(p, nbr, n, ...) MOID(p, n)
#define SYSCTL_QUAD(p, nbr, n, ...) MOID(p, n)
#define SYSCTL_INT(p, nbr, n, ...) MOID(p, n)
#define SYSCTL_STRING(p, nbr, n, ...) MOID(p, n)
inline void sysctl_register_oid(sysctl_oid *) {} inline void sysctl_unregister_oid(sysctl_oid *) {}
