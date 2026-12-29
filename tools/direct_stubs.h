// Stand-ins that let Plane.hpp / DirectScan.hpp compile in tests that never flip to a surface of WindowServer.
#pragma once
#include <cassert>
#include <stdint.h>
#include <stdlib.h>
#ifndef kIOReturnSuccess
typedef uint64_t IOByteCount;
enum { kIOReturnSuccess = 0, kIOMapAnywhere = 1, kIOMapDefaultCache = 2 };
#endif
static uint32_t fakeReg, *gRegs = &fakeReg;
struct IOMemoryMap {
    int refs = 0;
    void retain() { ++refs; }
    void release() { assert(refs > 0); --refs; }
    uint64_t getLength() { return 0; }
    uintptr_t getVirtualAddress() { return 0; }
};
struct IOMemoryDescriptor { uint64_t getLength() { return 0; } int prepare() { return 1; } void complete() {} void retain() {} void release() {}
    uint64_t getPhysicalSegment(uint64_t, IOByteCount *, int) { return 0; } IOMemoryMap *createMappingInTask(int, int, int) { return nullptr; } };
enum { kIOMemoryMapperNone = 4 };
static int kernel_task;
static void *IOMalloc(size_t n) { return malloc(n); }
#define OSSafeReleaseNULL(x) do { if (x) { (x)->release(); (x) = nullptr; } } while (0)
