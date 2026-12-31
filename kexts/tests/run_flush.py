#!/usr/bin/env python3
"""Build the real functions with host stubs, then check each case on a broken copy."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from plugin_excerpt import excerpt
import time

start = time.monotonic()
tests = Path(__file__).resolve().parent
root = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else tests.parent
acc = root / "XeGfxAccel/accel"
plugin = root.parent / "plugin"
nv = (acc / "nvrm-accel.cpp").read_text()
gl = (acc / "xeflip_glue.inc").read_text()

def section(src, begin, end="\n}\n"):
    i = src.index(begin)
    j = src.index(end, i)
    return src[i:j] + (end if end == "\n}\n" else "")

parts = {
    "sync.h": (acc / "xeflip_foreign_sync.h").read_text(),
    "pipe.h": (acc / "xeflip_pipe.h").read_text(),
    "plugin.h": excerpt(plugin, "nvmtl_gfx_opt.h", "nvmtl_cpu_write_number", "seed.inc"),
    "marks.inc": section(nv, "static int gSurfGpuOn = 1;")
                 + section(nv, "static const unsigned kSurfGpuWaitMs", "static bool nvSurfMark(")
                 + section(nv, "static bool nvSurfMark("),
    "geometry.inc": section(gl, "    if (gXfGeo[i][0] != W", "\n    }") + "}",
    "pageoff.inc": section(nv, "void NVResource::pageoff("),
    "selector.inc": section(nv, "static int nvsurfgpu_on_sysctl ")
                    + section(nv, "static unsigned nvSurfGpuEscape(")
                    + section(nv, "static IOReturn nvXeWsMark(IOExternalMethodArguments *a, uint64_t clientToken)\n{"),
    "send.inc": excerpt(plugin, "nvmtl_vk.c", "nvmtl_ws_cpu_seed(", "send.inc"),
    "plan.inc": "".join(section(gl, key) for key in (
        "static int nvxeflip_clwb_sysctl ", "static inline __attribute__((always_inline)) size_t xfFlushRegion(",
        "static bool xfTakeFlushLocked(", "static void xfForgetSlotSeedsLocked(", "static void xfRelease(int i)\n{")),
    "registry.inc": excerpt(plugin, "NVMTLObjects.m", "NVMTLSurfaceSeed", "registry.inc"),
    "bump.inc": excerpt(plugin, "NVMTLObjects.m", "NVMTLSurfaceSeed", "bump.inc"),
}

# Each named case must kill its assigned mutation even when run in isolation.
mutations = [
    ("pages", "noteWrite(md);\n                nvrm->callPlatformFunction", "nvrm->callPlatformFunction"),
    ("family unwired", "noteWrite(md);\n        IOAccelResource2::pageoff", "IOAccelResource2::pageoff"),
    ("alias", "sid && __atomic_load_n(&gXfSlotDstSid[i], __ATOMIC_ACQUIRE) == sid", "false"),
    ("staged", "noteWrite(md);\n                const IOByteCount w", "const IOByteCount w"),
    ("short", "noteWrite(md);\n                cpuUs", "cpuUs"),
    ("geometry", "gXf.s[i].key = 0u;", ""),
    ("gpu", "return raw - gpuLocks;", "return raw;"),
    ("before model", "sl->clean.tag != now.tag", "false"),
    ("after replaced", "locked == entry.readyRaw", "true"),
    ("race", "const uint32_t unlocked = s->getUnlockSeed();\n            const uint32_t locked = s->getLockSeed();",
             "const uint32_t locked = s->getLockSeed(); const uint32_t unlocked = s->getUnlockSeed();"),
    ("legacy", "if (mode != 3) return true;", "if (mode != 3) return mode == 2;"),
    ("held first", "locked == unlocked", "true"),
    ("processes", "sl->clean.owner != now.owner", "false"),
    ("replay", "entry.readyTag = 0;\n        if (id) break;", "if (id) break;"),
    ("wrap", "locked == entry.readyRaw", "locked && locked == entry.readyRaw"),
    ("disabled", "entry.readyEnableEpoch == __atomic_load_n(&gSurfEnableEpoch, __ATOMIC_ACQUIRE)", "true"),
    ("refused", "if (entry.sid == id) { entry.readyTag = 0; break; }", "if (entry.sid == id) break;"),
    ("exit", "if (entry.readyOwner == ownerToken)", "if (false)"),
    ("evict", "t->slots[lru].sid = sid;", "return nextGen;"),
    ("sleep mode", "entry.readyEpoch == stamp->modeEpoch", "true"),
    ("remap", "xfForgetSlotSeedsLocked(i);", ""),
    ("partial", "clwbMode != 2 || !sl->fullFlushed", "true || !sl->fullFlushed"),
    ("companion", "dstSid == waitSid &&", ""),
    ("kernel", "sl->clean.cpuWrites != now.cpuWrites", "false"),
    ("completion", "sl->gen == flushedRect.takeGen", "true"),
    ("protocol", "in[3] > 0xffffffffull ||", ""),
    ("registry", "if (delta == 1u) ++state->gpuLocks;", "++state->gpuLocks;"),
]
def build(objc):
    args = (["clang", "-fobjc-arc", "-framework", "Foundation", tests / "flush_surface.m"] if objc else
            ["clang++", "-std=c++17", "-fno-exceptions", "-fno-rtti", tests / "flush_test.cpp"])
    exe = work / ("surface" if objc else "flush")
    subprocess.run(args + ["-I", work, "-I", acc, "-fsanitize=address,undefined", "-fno-sanitize-recover=all",
                           "-o", exe], check=True)
    return exe

output = root.parent / "out"
output.mkdir(exist_ok=True)
with tempfile.TemporaryDirectory(dir=output) as tmp:
    work = Path(tmp)
    os.environ.update(TMPDIR=tmp, CLANG_MODULE_CACHE_PATH=tmp + "/modules")
    for name, text in parts.items():
        (work / name).write_text(text)
    host = build(False)
    for cases, _, _ in mutations:
        for case in cases.split():
            subprocess.run([build(True) if case == "registry" else host, case], check=True)
            print("PASS", case, flush=True)
    for cases, old, new in mutations:
        name, = [k for k, text in parts.items() if old in text]
        assert parts[name].count(old) == 1
        (work / name).write_text(parts[name].replace(old, new))
        exe = build(cases == "registry")
        for case in cases.split():
            result = subprocess.run([exe, case], capture_output=True, text=True)
            if result.returncode != 1 or "FAIL " not in result.stderr:
                raise RuntimeError(f"{case} did not reject {old!r}: {result.stderr}")
        print("REJECTED", cases, flush=True)
        (work / name).write_text(parts[name])
print(f"{len(mutations)} mutations rejected in {time.monotonic() - start:.2f}s")
