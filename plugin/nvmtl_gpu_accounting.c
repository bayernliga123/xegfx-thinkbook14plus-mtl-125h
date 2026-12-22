/* SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0 */
/* Standalone C translation unit for opt-in per-process Metal GPU accounting.
 * All IOKit reporting runs off the rendering/completion threads on a serial
 * utility dispatch queue. Disabled by default (requires NVMTL_GPU_ACCOUNTING=1);
 * gracefully no-ops when the accelerator lacks NVAccelGPUAccounting == 1. */
#include "nvmtl_gpu_accounting.h"
#include "nvmtl_gfx_opt.h"

#ifndef NVMTL_RELEASE
#define NVMTL_RELEASE 0
#endif

#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <dispatch/dispatch.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#ifdef __cplusplus
extern "C" {
#endif
void nvlog(const char *fmt, ...);
#ifdef __cplusplus
}
#endif

static pthread_mutex_t g_accounting_lock = PTHREAD_MUTEX_INITIALIZER;
static nvmtl_gpu_accounting_state g_accounting;
static io_connect_t g_accounting_connection;
static dispatch_queue_t g_accounting_queue;
static int g_accounting_on;
static int g_accounting_tried, g_accounting_pending;
static pid_t g_accounting_pid;
static uint64_t g_accounting_sequence, g_accounting_open_ns;

void nvmtl_gpu_accounting_open_with_enable(uint32_t accelerator, int enabled)
{
    if (!accelerator) return;
    pthread_mutex_lock(&g_accounting_lock);
    if (g_accounting_tried) { pthread_mutex_unlock(&g_accounting_lock); return; }
    g_accounting_tried = 1;
    /* Disabled by default: opening a Metal device must not create a reporting
     * client or background queue unless the user explicitly opts in. */
    if (enabled) {
        CFTypeRef property = IORegistryEntryCreateCFProperty((io_registry_entry_t)accelerator,
            CFSTR(NV_GPU_ACCOUNTING_PROPERTY), kCFAllocatorDefault, 0);
        int version = 0;
        if (property && CFGetTypeID(property) == CFNumberGetTypeID())
            CFNumberGetValue((CFNumberRef)property, kCFNumberIntType, &version);
        if (property) CFRelease(property);
        io_connect_t conn = IO_OBJECT_NULL;
        if (version == (int)NV_GPU_ACCOUNTING_VERSION &&
            IOServiceOpen((io_service_t)accelerator, mach_task_self(), NV_GPU_ACCOUNTING_CLIENT,
                &conn) == KERN_SUCCESS) {
            dispatch_queue_t q = dispatch_queue_create("com.nullmoth.nvmtl.gpu-accounting",
                dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
            if (q) {
                g_accounting_connection = conn;
                g_accounting_queue = q;
                g_accounting_pid = getpid();
                g_accounting_open_ns = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                __atomic_store_n(&g_accounting_on, 1, __ATOMIC_RELEASE);
                nvlog("vk: per-process GPU accounting enabled (completed timestamps, batched reports)");
            } else {
                IOServiceClose(conn);
            }
        }
    }
    pthread_mutex_unlock(&g_accounting_lock);
}

void nvmtl_gpu_accounting_open(uint32_t accelerator)
{
    const char *setting = getenv("NVMTL_GPU_ACCOUNTING");
    const char *ws_setting = getenv("NVMTL_WS_GPU_ACCOUNTING");
    const int enabled = nvmtl_should_open_gpu_accounting(NVMTL_RELEASE, getprogname(), setting, ws_setting);
    nvmtl_gpu_accounting_open_with_enable(accelerator, enabled);
}

uint64_t nvmtl_gpu_accounting_submit_stamp(void)
{
    if (!__atomic_load_n(&g_accounting_on, __ATOMIC_RELAXED))
        return 0;
    return mach_absolute_time();
}

static void nvmtl_gpu_accounting_flush(void *ctx)
{
    (void)ctx;
    nv_gpu_accounting_report report;
    memset(&report, 0, sizeof report);
    report.version = NV_GPU_ACCOUNTING_VERSION;
    pthread_mutex_lock(&g_accounting_lock);
    g_accounting_pending = 0;
    report.sequence = ++g_accounting_sequence;
    report.busy_ns = g_accounting.busy_ns;
    report.last_submit_absolute = g_accounting.last_submit_absolute;
    const io_connect_t connection = g_accounting_connection;
    pthread_mutex_unlock(&g_accounting_lock);
    if (!connection) return;
    const kern_return_t result = IOConnectCallStructMethod(connection, NV_GPU_ACCOUNTING_REPORT,
        &report, sizeof report, NULL, NULL);
    if (result != KERN_SUCCESS) {
        __atomic_store_n(&g_accounting_on, 0, __ATOMIC_RELEASE);
        pthread_mutex_lock(&g_accounting_lock);
        g_accounting_connection = IO_OBJECT_NULL;
        pthread_mutex_unlock(&g_accounting_lock);
        IOServiceClose(connection);
        nvlog("vk: GPU accounting unavailable (0x%x); rendering continues", result);
    }
}

void nvmtl_gpu_accounting_complete(double start_s, double end_s,
    uint64_t host_after_ns, uint64_t submitted_absolute)
{
    if (!__atomic_load_n(&g_accounting_on, __ATOMIC_ACQUIRE) || getpid() != g_accounting_pid)
        return;
    long double a = (long double)start_s * 1000000000.0L;
    long double b = (long double)end_s * 1000000000.0L;
    if (!isfinite(a) || !isfinite(b) || a < 1.0L || b >= (long double)UINT64_MAX || b <= a)
        return;
    /* Calibration uncertainty must not charge time before the connection was
     * opened or after this completion was observed by the host. */
    if (a < (long double)g_accounting_open_ns) a = (long double)g_accounting_open_ns;
    if (b > (long double)host_after_ns) b = (long double)host_after_ns;
    if (b <= a) return;
    pthread_mutex_lock(&g_accounting_lock);
    const int added = nvmtl_gpu_accounting_add(&g_accounting, (uint64_t)a, (uint64_t)b,
        submitted_absolute);
    if (added && !g_accounting_pending && g_accounting_connection && g_accounting_queue) {
        g_accounting_pending = 1;
        /* A delayed tail report also delivers the last completed buffer when
         * the application goes idle. There is no idle polling timer. */
        dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC),
            g_accounting_queue, NULL, nvmtl_gpu_accounting_flush);
    }
    pthread_mutex_unlock(&g_accounting_lock);
}
