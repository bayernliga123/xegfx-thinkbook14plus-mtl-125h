# xkpi

Overlay for the XeGfx build (`XEGFX_OVERLAY`, see `harness/score.py`): replacements for drm-kmod files
that are GPL-only, so the kext contains no GPL-only code, and LinuxKPI fixes not yet in FreeBSD.

Base revision of drm-kmod: `c16de0f9fa84`. FreeBSD (`~/src/xe-src/freebsd`): `f461e7b8842a` (31 October 2026).

| Path | Origin | Licence |
|---|---|---|
| `include/linux/dma-buf.h`, `dma-fence-unwrap.h`, `sync_file.h`, `src/dmabuf/nmx_dma_buf.c`, `nmx_dma_fence_unwrap.c` | NullMoth, nvidia-macos-driver commit bf2dee3, `gpu-port/xkpi/override/` (audited: Hackintosh `research/repository-audits/nullmoth-gpu-port.md`) | PolyForm Noncommercial 1.0.0 |
| `include/uapi/linux/sync_file.h` | Linux v6.14 | GPL-1.0+ WITH Linux-syscall-note (interface header) |
| `include/drm/drm_format_helper.h` | written for this fork | MIT |
| `include/drm/xg_nt_write.h` | written for this fork: one-dword non-temporal write for memory the media GPU and GuC read without snooping | MIT |
| `src/i915/intel_guc_ct.c`, `intel_guc_submission.c` | i915 GuC transport and submission adapted for XeGfx; tail and head writes go through `xg_nt_write.h` | MIT |
| `exclude.txt` | written for this fork | MIT |
| `src/lkpi/linux_schedule.c` | FreeBSD `sys/compat/linuxkpi/common/src/linux_schedule.c` (freebsd-src d2145e9) with one change: `woken_wake_function` sets `TASK_WAKING` under the channel lock, so a wake between a waiter's condition check and `schedule_timeout()` is not lost (GuC replies timed out). The bug and fix were found by [VedCloud/Meteor-Lake-Xe-LPG-Metal-Graphics](https://github.com/VedCloud/Meteor-Lake-Xe-LPG-Metal-Graphics) (ROADMAP Phase 4, `override/src/linux_schedule.c`) | BSD-2-Clause, as the FreeBSD file |
| `src/lkpi/linux_page.c` | FreeBSD `sys/compat/linuxkpi/common/src/linux_page.c` (freebsd-src d2145e9) with `vmap()`, `linuxkpi_vmap_pfn()` and `vunmap()` rewritten to map through XeGfx's `xg_vm_vmap_pa()` at an address IOKit picks, since kva_alloc + pmap_qenter cannot overlay pages on Tahoe (Legion N-221) | BSD-2-Clause, as the FreeBSD file |
| `src/i915/intel_breadcrumbs.c` | drm-kmod `drivers/gpu/drm/i915/gt/intel_breadcrumbs.c` with two changes: its local includes say `gt/` because the file builds from here, and `signal_irq_work()` reads the next signaler before the loop body can drop the last reference to the current one. That is the upstream patch "drm/i915/gt: Fix ce use-after-free in signal_irq_work()" by Wentao Liang (linux-kernel, 2026-09-16), written with FreeBSD LinuxKPI's RCU list macros; [VedCloud/Meteor-Lake-Xe-LPG-Metal-Graphics](https://github.com/VedCloud/Meteor-Lake-Xe-LPG-Metal-Graphics) hit this use-after-free on Meteor Lake | MIT, as the i915 file |
| `src/i915/intel_gsc_fw.c`, `intel_gsc_proxy.c`, `intel_gsc_uc.c`, `intel_gsc_uc_heci_cmd_submit.c`, `intel_huc_fw.c` | i915 GT firmware, GSC proxy and cache coherency adaptations for XeGfx | MIT |
| `src/i915/intel_pxp.c`, `intel_pxp_gsccs.c`, `i915_gem_context.c` | i915 PXP sessions, GSC command submission and protected context lifetime changes | MIT |
| `src/i915/intel_pxp_tee.c`, `intel_pxp_debugfs.c` | XeGfx stubs for the i915 TEE and debugfs interfaces on XNU | MIT |
| `src/i915/intel_hdcp_gsc.c` | i915 display HDCP transport adapted for standalone GSC requests | MIT |
| `src/i915/xg_i915_exec.c` | written for this fork: the XeGfx stage 4 GT check, the stage 5 per-engine request and the stage 6 store-dword check | MIT |
| `src/i915/xg_i915_map.c` | written for this fork: GEM mapping through ioctls, with the struct layout and ioctl numbers of NullMoth's Darwin libdrm patch so that patch works unchanged (an interface, no code taken) | MIT |
| `src/i915/xg_drm_sync.c`, `xg_drm_sync.h` | written for this fork: a GEM object's implicit fences to and from a syncobj, following Linux's dma-buf sync_file export and import, and `DRM_IOCTL_GET_PCIINFO` | MIT |
| `src/i915/intel_display_device.c` | drm-kmod `drivers/gpu/drm/i915/display/intel_display_device.c` with its own headers written as `display/` and one addition: the tunable `compat.linuxkpi.i915_xegfx_no_display` (default 1) sends the probe down i915's no-display path, because `disable_display` still sets up every connector (Legion N-223) | MIT, as the i915 file |
| `src/drm/xg_drm_nohelpers.c` | Local stubs for generic DRM connector and writeback calls. The separate GSC path uses `intel_hdcp_gsc.c`. | MIT |
| `src/i915/i915_gem_stolen.c` | drm-kmod `drivers/gpu/drm/i915/gem/i915_gem_stolen.c` with its own header include written as `gem/`, and `xg_stolen_start()`: the stolen allocator starts after the firmware's console image when pipe A was lit at probe. The lesson came from VedCloud's port and kitsuneislife/nmx-intel | MIT, as the i915 file |
| `src/i915/i915_vma.c`, `i915_gem_object.c`, `i915_active.c`, `intel_rps.c` | drm-kmod i915 files of the same name, each with one Linux fix: `4cd3c5bdf167`, `d2da6696e0c4`, `1e33f0de5fdc` and `936b73feab5c` | MIT, as the originals |
| `src/i915/i915_request.c`, `i915_gpu_error.c` | drm-kmod i915 files of the same name. XeGfx tasks are not freed after an RCU grace period, so a waiter stays until its waker is done with the task, and an error capture holds a reference to the task it names | MIT, as the originals |
| `src/drm/drm_gem.c`, `drm_file.c`, `drm_syncobj.c` | drm-kmod `drivers/gpu/drm/` files of the same name: a handle becomes visible only when it is complete (Linux `bd46cece51a3`), no grace period when another thread uses the file, a stack array and one lock per lookup for up to 8 sync objects | MIT, as the originals |
| `src/i915/intel_engine_heartbeat.c`, `intel_engine_pm.c`, `intel_gsc.c`, `intel_gt.c`, `intel_guc_fw.c`, `intel_guc_slpc.c`, `i915_gem_execbuffer.c`, `i915_gem_shmem.c`, `i915_gem_shrinker.c`, `i915_gem_userptr.c`, `src/dmabuf/dma-resv.c` | drm-kmod files of the same name; `exclude.txt` gives the change in each | MIT, as the originals |
| `src/i915/intel_tlb.c`, `intel_reset.c`, `intel_gtt.c`, `intel_ppgtt.c`, `i915_gem_pages.c` | drm-kmod i915 files of the same name. These changes track GPU address cache invalidation before reclaiming pages. See `exclude.txt` for the changes and the [changelog](../CHANGELOG.md) for the memory-pressure exception. | MIT, as the originals |
| `src/lkpi/linux_tasklet.c` | FreeBSD `sys/compat/linuxkpi/common/src/linux_tasklet.c` with FreeBSD commit `f739d9f46c24`: do not wait for a tasklet that is queued and disabled | BSD-2-Clause, as the original |
| `src/lkpi/linux_idr.c`, `linux_lock.c`, `linux_shmemfs.c`, `include/linux/spinlock.h`, `include/linux/xarray.h` | FreeBSD LinuxKPI files of the same name; `exclude.txt` and the file heads give the change in each | BSD-2-Clause, as the originals |

# userland

| Path | Origin | Licence |
|---|---|---|
| `patches/mesa-macos.patch`, `patches/libdrm-macos.patch`, `tools/vkprobe.c`, `drmlist.c`, `fill.comp` | NullMoth, nvidia-macos-driver commit bf2dee3, `gpu-port/` (audited) | PolyForm Noncommercial 1.0.0 |
| `scripts/`, `BUILD.md`, `*.ini` | written for this fork | BSD 2-Clause |
| `patches-fork/` | see `userland/patches-fork/README.md` for the base commits and the changes | MIT, with NullMoth's PolyForm Noncommercial 1.0.0 Darwin patches inside |
| `patches/libdrm-xegfx.patch`, `patches/mesa-xegfx.patch` | written for this fork, applied after NullMoth's two patches: dma-buf and sync_file stand-ins in libdrm, Mesa ioctls and GEM mapping through libdrm | MIT |

Upstream sources the scripts fetch: [Mesa](https://gitlab.freedesktop.org/mesa/mesa) bffd919 (MIT) and [libdrm](https://gitlab.freedesktop.org/mesa/drm) b97cbde (MIT).
