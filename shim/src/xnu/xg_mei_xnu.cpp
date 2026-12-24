#include <IOKit/IOLib.h>
#include <IOKit/IOService.h>
#include <IOKit/IOWorkLoop.h>
#include <IOKit/IOFilterInterruptEventSource.h>
#include <IOKit/IOTimerEventSource.h>
#include <IOKit/IODeviceMemory.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <kern/clock.h>
#include <kern/thread.h>
#include <pexpert/pexpert.h>
#include <sys/errno.h>
#include "xg_mei_proto.h"

extern "C" void xg_irqoff_mark(int, const void *);
extern "C" void xg_irqoff_clear(void);

static IOPCIDevice *pci;
static IOService *client;
static IOMemoryMap *bar;
static volatile uint32_t *base;
static IOLock *mutex;
static IOWorkLoop *loop;
static IOFilterInterruptEventSource *irq;
static IOTimerEventSource *timer;
static bool pending, opened;
static uint16_t savedCommand;
static unsigned resumePending, resumeRetries;

static uint32_t readReg(void *, uint32_t r) { return base[r/4]; }
static void writeReg(void *, uint32_t r, uint32_t v) { base[r/4] = v; }
static uint32_t cfg32(void *, uint16_t r) { return pci->configRead32(r); }
static uint8_t cfg8(void *, uint16_t r) { return pci->configRead8(r); }
static void set8(void *, uint16_t r, uint8_t v) { pci->configWrite8(r, v); }
static void lockCore(void *) { IOLockLock(mutex); }
static void unlockCore(void *) { IOLockUnlock(mutex); }
static void delayUs(void *, uint32_t us)
{
    if (us >= 1000) IOSleep(us / 1000);
    else IODelay(us);
}

static uint64_t nowMs(void *)
{
    uint64_t ns;
    absolutetime_to_nanoseconds(mach_absolute_time(), &ns);
    return ns / 1000000;
}

static int waitIRQ(void *, uint32_t ms)
{
    uint64_t deadline;
    clock_interval_to_deadline(ms, kMillisecondScale, &deadline);
    IOLockLock(mutex);
    if (!pending && !xg_mei_sleeping())
        IOLockSleepDeadline(mutex, &pending, deadline, THREAD_UNINT);
    pending = false;
    IOLockUnlock(mutex);
    return xg_mei_sleeping() ? -ESHUTDOWN : 0;
}

static const xg_mei_ops ops = {
    readReg, writeReg, cfg32, cfg8, set8, waitIRQ, delayUs, nowMs, lockCore, unlockCore
};

static bool filterIRQ(OSObject *, IOFilterInterruptEventSource *)
{
    xg_irqoff_mark(2, (const void *)filterIRQ);
    bool ours = xg_mei_irq();
    xg_irqoff_clear();
    return ours;
}

static void wakeWaiters()
{
    IOLockLock(mutex);
    pending = true;
    IOLockWakeup(mutex, &pending, false);
    IOLockUnlock(mutex);
}

static void handleIRQ(OSObject *, IOInterruptEventSource *, int)
{
    wakeWaiters();
    xg_mei_service();
}

static void tick(OSObject *, IOTimerEventSource *source)
{
    if (__atomic_load_n(&resumePending, __ATOMIC_ACQUIRE)) {
        uint16_t cmd = pci->configRead16(4);
        if (cmd == 0xffff) {
            if (++resumeRetries < 200) {
                source->setTimeoutMS(50);
                return;
            }
            __atomic_store_n(&resumePending, 0, __ATOMIC_RELEASE);
            return;
        }
        if ((cmd & 6) != 6)
            pci->configWrite16(4, cmd | 6);
        if (irq) irq->enable();
        int e = xg_mei_reconnect();
        if (e == 0) {
            __atomic_store_n(&resumePending, 0, __ATOMIC_RELEASE);
            resumeRetries = 0;
            if (!irq && !xg_mei_sleeping() && xg_mei_proxy_is_available())
                source->setTimeoutMS(10);
        } else if (e != -ESHUTDOWN && e != -ENODEV && ++resumeRetries < 200) {
            source->setTimeoutMS(50);
        } else if (e != -ESHUTDOWN) {	/* suspend cleared it already, and a new wake may have set it again */
            __atomic_store_n(&resumePending, 0, __ATOMIC_RELEASE);
        }
        return;
    }
    xg_mei_service();
    if (!irq && !xg_mei_sleeping() && xg_mei_proxy_is_available())
        source->setTimeoutMS(10);
}

static IOPCIDevice *findME()
{
    auto match = IOService::serviceMatching("IOPCIDevice");
    if (!match) return nullptr;
    auto it = IOService::getMatchingServices(match);
    match->release();
    if (!it) return nullptr;
    IOPCIDevice *found = nullptr;
    while (auto obj = it->getNextObject()) {
        auto p = OSDynamicCast(IOPCIDevice, obj);
        if (!p || p->getBusNumber() || p->getDeviceNumber() != 0x16 ||
            p->getFunctionNumber() || p->configRead16(0) != 0x8086 ||
            (p->configRead32(8) >> 8) != 0x078000) continue;
        switch (p->configRead16(2)) {
        case 0x7e70: case 0x7f68: case 0xa870: case 0xe370: case 0xe470:
            p->retain();
            found = p;
        }
        if (found) break;
    }
    it->release();
    return found;
}

static unsigned attachIRQ()
{
    for (int msi = 1; msi >= 0; msi--) {
        for (int i = 0, type; i < 256; i++) {
            if (pci->getInterruptType(i, &type) != kIOReturnSuccess) break;
            if (!!(type & kIOInterruptTypePCIMessaged) != msi) continue;
            irq = IOFilterInterruptEventSource::filterInterruptEventSource(
                client, handleIRQ, filterIRQ, pci, i);
            if (!irq) continue;
            if (loop->addEventSource(irq) == kIOReturnSuccess) return msi ? 1 : 2;
            irq->release();
            irq = nullptr;
        }
    }
    return 0;
}

void xg_mei_prepare_sleep(void)
{
    xg_mei_gate();
    if (mutex) wakeWaiters();
}

int xg_mei_suspend(void)
{
    if (!pci) return -ENODEV;
    xg_mei_prepare_sleep();
    timer->cancelTimeout();
    __atomic_store_n(&resumePending, 0, __ATOMIC_RELEASE);
    int e = xg_mei_core_suspend();
    if (irq) irq->disable();
    return e;
}

void xg_mei_resume_early(void)
{
    if (!pci) return;
    uint16_t cmd = pci->configRead16(4);
    resumeRetries = 0;
    xg_mei_gate_waking();
    __atomic_store_n(&resumePending, 1, __ATOMIC_RELEASE);
    if (cmd == 0xffff) {
        timer->setTimeoutMS(50);
        return;
    }
    pci->configWrite16(4, cmd | 6);
    if (irq) irq->enable();
    timer->setTimeoutMS(0);
}

void xg_mei_fini(void)
{
    xg_mei_prepare_sleep();
    if (timer) {
        timer->cancelTimeout();
        loop->removeEventSource(timer);
        timer->release();
        timer = nullptr;
    }
    if (irq) {
        irq->disable();
        loop->removeEventSource(irq);
        irq->release();
        irq = nullptr;
    }
    xg_mei_unbind();
    if (loop) { loop->release(); loop = nullptr; }
    if (bar) { bar->release(); bar = nullptr; }
    if (opened) {
        if (savedCommand != 0xffff) pci->configWrite16(4, savedCommand);
        pci->close(client);
        opened = false;
    }
    if (client) { client->release(); client = nullptr; }
    if (pci) { pci->release(); pci = nullptr; }
    if (mutex) { IOLockFree(mutex); mutex = nullptr; }
    pending = false;
    resumePending = 0;
}

static int attach()
{
    client = new IOService;
    if (!client || !client->init()) return -ENOMEM;
    if (pci->isOpen() || !pci->open(client)) return -EBUSY;
    opened = true;
    savedCommand = pci->configRead16(4);
    if (savedCommand == 0xffff) return -ENODEV;
    pci->configWrite16(4, savedCommand | 6);
    bar = pci->mapDeviceMemoryWithRegister(0x10, kIOMapInhibitCache);
    if (!bar || bar->getLength() < 0x804 || !bar->getVirtualAddress()) return -ENODEV;
    base = (volatile uint32_t *)bar->getVirtualAddress();
    mutex = IOLockAlloc();
    loop = IOWorkLoop::workLoop();
    if (!mutex || !loop) return -ENOMEM;
    timer = IOTimerEventSource::timerEventSource(client, tick);
    if (!timer) return -ENOMEM;
    if (loop->addEventSource(timer) != kIOReturnSuccess) {
        timer->release();
        timer = nullptr;
        return -EIO;
    }
    unsigned mode = attachIRQ();
    int e = xg_mei_bind(&ops, nullptr, mode);
    if (e) return e;
    if (irq) irq->enable();
    else timer->setTimeoutMS(10);
    return 0;
}

int xg_mei_init(void)
{
    if (PE_parse_boot_argn("-xegfxnomei", nullptr, 0)) return -ENODEV;
    if (pci) return -EBUSY;
    pci = findME();
    if (!pci) return -ENODEV;
    int e = attach();
    if (e) xg_mei_fini();
    return e;
}
