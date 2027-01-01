# Changelog

## ThinkBook r120 — Metal driver and Mesa

This is the r120 source. It passed the tests below on the GPU of the ThinkBook. It has run there as the installed driver since 1 January 2027. Only the Metal driver, Mesa, the shader store and the trust list are new. The kexts and the translator are those of r119.

### What you notice

- What a kernel writes into a texture with an sRGB format arrives. r119 and every earlier release lost 64 of 96 test cases: writes through a linear view of an sRGB texture, writes to any mip level or slice but the first, and writes through an sRGB view of a linear texture. Apple's driver gets all 96 right on GitHub's machines, and now this driver does too. In an app the fault looks like a missing effect layer or a picture that does not change.
- A kernel can write an `A8Unorm` texture that it gets from an argument buffer.
- A kernel that reads and writes the same sRGB texture (`access::read_write`) reads linear values.
- New render shaders are ready sooner. A pipeline that took 57 ms takes 42 ms, one of 41 ms takes 29 ms (median of 5, load average 3.3). A shader that was compiled before comes from the store as it did.

### What changed

- Textures with an 8 bit RGBA or BGRA sRGB format and write usage have real storage usage now, in heaps, on IOSurfaces and on buffers too. The second image, which the driver copied back after each dispatch, is gone for them. A write through a linear view stores the bytes as they are.
- A write through an sRGB view uses the linear view and a variant of the kernel that applies the sRGB curve to the writes of exactly these textures (`plugin/nvmtl_srgb.h`). The driver edits the SPIR-V and keeps one variant per set of texture slots. Kernels without such writes run as before.
- `A8Unorm` textures are written through a real A8 view (`VK_FORMAT_A8_UNORM_KHR`, needs `VK_KHR_maintenance5`).
- Mesa compiles a fragment shader for SIMD8, SIMD16 and SIMD32 at the same time, from 64 NIR instructions on. The result is taken in the same order as before, so the machine code is the same: 602 of 602 programs of 200 pipelines, byte for byte. ThreadSanitizer, AddressSanitizer and UndefinedBehaviorSanitizer report nothing for eight shaders that six threads compile 30 times. `BRW_FS_THREADS=0` switches it off.
- A slot of the sampler heap is given to another sampler only after the GPU has finished every command buffer that could still use it. An image that is being moved keeps its new memory when the copy did not finish.

### Tested

- `srgb_writes` (96 cases), `srgb_more` (68 cases: shapes, heaps, IOSurface, buffer textures, read and write, argument buffers, arrays with a loaded index, indirect command buffers, render targets, two threads) and `texture_views` (random views of random textures): 1.2 million comparisons, 0 wrong. r119 fails 64, 58 and thousands of them. The programs are on the branch `ci` in `tools/metal/compare`.
- Random render passes and random orders of commands across queues, 100 sequences each, 0 wrong.
- 115 of 115 Metal test sets and 116 Metal Performance Shaders checks. `image_filters` (2) and `mpscnn` (4) fail as in r119.
- The installer: 96 rehearsed cases with 256 runs, among them a cut after every change on the disk.
- The repo-only host tests: 83 of 83, ten more need external sources. Eight tests of the Metal plugin are new in `tools/run-host-tests.sh`; they need macOS.

### Known limits

- XeGfx 0.0.76: reading `debug.xegfx_vm` before stage 4 hangs the reader until the next restart. `sysctl -a` and `sysctl debug` read it too. Found by the tester of the HONOR laptop on 1 January 2027. A repair is in work for XeGfx 0.0.77.
- After a GPU reset, indirect draws can read old data that a vertex or fragment shader wrote just before. A restart ends this. The cause is not proven yet.
- Cube textures that are sampled with gradients and a maximum anisotropy above 1, or with a min or max reduction, can still differ from Apple silicon.
- With the lock wait on, a reader may not wait for a picture that the GPU itself chooses to write (draw commands made on the GPU).
- A pointer to a constant table inside a shader is still refused.

## ThinkBook r119 — XeGfx 0.0.76, Metal driver and translator

This is the r119 source. It was installed on the ThinkBook on 1 January 2027 on top of r118. The check script reported no fault, and three window tests at 90 Hz on battery gave 90, 90 and 89 frames per second. Sleep and an external display have not been tested with it yet. XeGfx is 0.0.76. XeGfxAccel 0.9.37, XeGfxIntelFB 0.9.71 and XeGfxAGDC 0.1.6 are as in r118. Mesa is as in r118. The Metal driver and the translator are new.

### What you notice

- A training step of an MPSGraph no longer loses weights. Mesa compressed a texture in an MTLHeap that a kernel writes. After it gave its place to a buffer or another texture (`makeAliasable`, or release in a placement heap), compressed lines in the GPU cache could be written back over the new owner. Such textures are not compressed any more. A test of 20 networks and 20 rounds has no wrong value now.
- An old picture no longer overwrites new data in a heap. Some textures cannot be written by a kernel directly (A8Unorm, sRGB formats, some IOSurface formats), so the driver writes them through a second image. That image was copied back after every dispatch of the encoder, also after one that did not write it. Now only what the dispatch can write is copied. A test of 12 formats and 960 cases had 177 wrong in r118 and none in r119.
- What a kernel writes into these textures arrives also when the texture was bound before the pipeline that writes it, or while another pipeline only read it. Before, the write was lost in 12 of 36 test cases.
- About 1000 samplers with an opaque border or an LOD bias work in argument buffers at the same time. Before, about 500 used up the sampler heap.
- A fragment function that mixes a sampler argument with a sampler from an argument buffer is no longer refused.
- The two new parts of XeGfx 0.0.76 are off by default. Nothing changes until you switch them on.

### What changed

- Metal driver: a texture in an MTLHeap that a kernel writes is not compressed. For a texture that a kernel cannot write directly, only what the dispatch can write is copied back from the second image. The write to those textures no longer depends on the order of the set calls. Samplers with an opaque border or an LOD bias take four slots in a row, the others one. Both kinds shared the same slots; now runs of four grow from one end (at most three quarters) and single slots from the other.
- Translator: it no longer refuses a fragment function that mixes a sampler argument with a sampler from an argument buffer.
- XeGfx 0.0.76: `debug.xegfx_cpu_lat_us` (0, or 10 to 2000) and `debug.xegfx_cpu_lat_hold_ms` (5) ask the CPU, while the GPU works and a few milliseconds longer, not to enter its deepest idle states. The aim is shorter waits for short GPU jobs. This is not measured inside the kernel yet. `debug.xegfx_reset_wa` (1) compares, after a GPU reset, the registers that hold hardware workarounds with their wanted values and writes differences to the log. 2 would also repair them and is not recommended yet.

### Tested

- 115 of 115 Metal test sets, 355 Metal, 107 shading language and 116 Metal Performance Shaders checks.
- 3206 unit tests of the translator.
- Random heaps on the CPU model, 120 sequences.
- New programs on the branch `ci` (`tools/metal/compare`): `heap_place`, `heap_writers`, `late_tables`, `heap_random`, `texture_order` and `late_commands`. On GitHub's machines with an Apple chip, `texture_order`, `heap_place`, `heap_writers` and `heap_random` pass with macOS 15 and macOS 26, and `late_tables` and `late_commands` pass with macOS 26. With macOS 15 these two stop with an abort.
- Host tests: the repo-only runner selects 75 tests, all pass; it skips ten that need external sources.

### Known limits

- A kernel cannot write an A8Unorm texture that it gets from an argument buffer; the write is lost. Bound directly it works.
- After a GPU reset, indirect draws can read old data that a vertex or fragment shader wrote just before. A restart ends this. r115 and r117 do the same. The cause is not proven yet.
- Cube textures that are sampled with gradients and a maximum anisotropy above 1, or with a min or max reduction, can still differ from Apple silicon.
- With the lock wait on, a reader may not wait for a picture that the GPU itself chooses to write (draw commands made on the GPU).
- A pointer to a constant table inside a shader is still refused.

## ThinkBook r118 — Metal driver, translator and Mesa

This is the r118 source. It was installed on the ThinkBook on 1 January 2027 on top of r117. The check script reported no fault, and three window tests at 90 Hz on AC power gave 90 frames per second each. The kexts are those of r117: XeGfx 0.0.75, XeGfxAccel 0.9.37, XeGfxIntelFB 0.9.71, XeGfxAGDC 0.1.6.

### What you notice

- A draw call costs less CPU time: about a third less in the pattern that Chrome uses for WebGL (0.95 to 0.63 µs), between 19 and 40 percent less in six other patterns.
- Clearing a colour target to any colour is fast again when the program did not ask for a texture view in another format. A render pass that only clears a 1920x1080 target took 228 µs of GPU time and now takes 7 µs; with a depth buffer it went from 216 to 44 µs.
- Samplers that depend on how the shader uses them give the values of Apple silicon in more cases: an opaque white or black border with integer textures, and the LOD bias with explicit gradients. An opaque border with a gradient sample of an integer texture is no longer refused.
- The desktop comes up with graphics a few seconds sooner. The start script needed 12 s until it saw the first pictures; the five starts before took 14 to 25 s. WindowServer ignores the polite signal to end, so the script no longer waits for it.
- The start script has a debug door for testers: `DEBUG=1`, or the file `/Library/XeGfx/desktop/debug` for the start at boot, writes down every command, all reports and the messages of the kernel, and ends WindowServer without SIGKILL. The laptop runs the script without this door; it is tested with stand-in commands only.

### What changed

- Metal driver: an unchanged binding takes no lock, retain or message send. A sampler can have up to three twins, and the shader says which slots need one. Colour targets name the formats of their views, so Mesa can keep the fast clear. The pool of render targets and placement heaps follow the same rule.
- Translator: it writes into the shader which sampler slots need a twin.
- Mesa: a fast clear no longer runs past the last layer of an array or cube image. It could overwrite the image behind it, and once it hung the GPU in a test. An isolated change of the index buffer is packed without two scans of the state.
- Start scripts: the two kernel parts of r117 (`debug.nvaccel_lock_wait`, `debug.xegfx_reclaim`) are switched on after the first picture of the desktop. They stay off in the kexts themselves and in the start right after a kernel panic.

### Tested

- The full set of the release before gave the same results: 115 of 115 Metal test sets, 355 Metal, 107 shading language and 116 Metal Performance Shaders checks, 80 of 80 OpenGL checks in two versions, 24 parts of the video tests, and all shader generators without a wrong result except the one for samplers (cube textures, see below).
- Random sequences of clears next to other images, of sampler uses and of changing bindings, each compared with a model on the CPU. A build with known faults was caught by them.
- Four threads that share one pipeline and release their buffers right after binding: 32,928 pictures, none wrong.

### Known limits

- After a GPU reset, indirect draws can read old data that a vertex or fragment shader wrote just before. A restart ends this. r115 and r117 do the same. The cause is not proven yet.
- Cube textures that are sampled with gradients and a maximum anisotropy above 1, or with a min or max reduction, can still differ from Apple silicon.
- More than about 500 different samplers with an opaque border or LOD bias in argument buffers at the same time use up the sampler heap.
- A fragment function that mixes a sampler argument with a sampler from an argument buffer can be refused.
- With the lock wait on, a reader may not wait for a picture that the GPU itself chooses to write (draw commands made on the GPU).
- A pointer to a constant table inside a shader is still refused.

## ThinkBook r117 — XeGfx 0.0.75, XeGfxAccel 0.9.37, Metal driver and translator

This is the r117 source. It was installed on the ThinkBook on 1 January 2027 on top of r115. r116 held only the two kexts and was never installed. The check script reported no fault. Three window tests at 90 Hz on AC power gave 90, 90 and 89 frames per second. XeGfxIntelFB (0.9.71), XeGfxAGDC (0.1.6), Mesa and the video encoder did not change.

### What you notice

- Draws and dispatches after an indirect command buffer use the pipeline, buffers and state of their own encoder again, as on Apple silicon. Before, they went on with what the last command of that buffer had set.
- A buffer that is bound with an offset at its end and then moved back is read. Before, the shader still read the buffer that was bound earlier.
- A sampler with pixel coordinates reads the right texel when the shader picks it from an array at run time.
- The two kernel parts below are off by default. Nothing changes until you switch them on.

### What changed

- `XeGfxAccel 0.9.37`: the wait of a CPU lock for the GPU is repaired (`debug.nvaccel_lock_wait`, 0 by default). It now counts resources of IOAcceleratorFamily2 only while it holds the accelerator lock. The end of a GPU job no longer waits for a screen flip, and a wait that ran out no longer touches the device cache.
- `XeGfx 0.0.75`: idle graphics memory can go back to macOS in a shortage (`debug.xegfx_reclaim`, 0 by default; 1 follows macOS, 2 and 4 act as if memory were short, for tests). The driver reads the level with `mach_vm_pressure_level_monitor()`. A level that cannot be read no longer counts as a shortage. The pages of a surface that a program still has stay until the GPU has confirmed that it lets go.
- Metal driver: the three repairs above. Images that are copies of a surface wait for each other when they share a plane, and a copy that fails now fails its command buffer. This second part works only while the lock wait is on.
- Translator: seven repairs for shaders that choose between textures. A shader is refused when the translator cannot tell which texture it reads.

### Tested with both kernel parts on

- Lock wait: 17 of 17 cases, 60 random sequences without a fault, and three programs at once. 807 locks waited, the longest for 30 ms, none reached the limit.
- Idle memory: 240 MB went back, 6,870 comparisons of pictures were right, and the GPU was not reset.
- A run of five minutes with both parts on: locks, many threads, OpenGL (80 of 80 in each of three versions, for the first time), 24 parts of the video tests and 1,294 WebGPU cases in Safari's WebKit. 2,764 more locks waited. No kernel panic, no GPU reset, and no fault that the release before did not have. macOS was not short of memory in that run.
- One sleep and wake with both parts on, without a fault.

### Known limits

- With the lock wait off, a program that reads a shared picture right after the GPU drew into it can still get the old picture. Two 4:2:2 images on one surface can give old pixels as well.
- With the wait on, a reader may not wait for a picture that the GPU itself chooses to write (draw commands made on the GPU).
- An integer texture that is read outside its edges with an opaque white or opaque black border gives wrong values. The LOD bias of a sampler is added to explicit gradients, which Apple silicon does not do. A gradient sample of an integer texture with an opaque border is refused.
- A pointer to a constant table inside a shader is still refused.

## ThinkBook r115 — XeGfx 0.0.74, XeGfxAccel 0.9.36, Metal driver, translator, Mesa and video encoder

This is the r115 source. It was installed on the ThinkBook on 1 January 2027 on top of r114. The check script reported no fault. Three window tests at 90 Hz on AC power gave 90, 90 and 85 frames per second. Five minutes after the start, a test of the new CPU lock wait ended in a kernel panic. **The wait is off**, see Known limits. XeGfxIntelFB (0.9.71) and XeGfxAGDC (0.1.6) did not change.

### What you notice

- The AV1 encoder takes every size from 65 to 4096 pixels. Before, both sides had to be a multiple of 8. A side of 64 or less is refused, because it hung the GPU.
- Shaders with null pointers, and shaders that choose between two buffers beside textures, now give the right results. The second kind read zeros.
- A texture view that changes the order of the channels, also of a depth texture, now behaves as on Apple silicon. A view that names no order reads the stored channels.
- Drawings with large vertex strides, which WebGPU allows, are now right. So are vertices in the shared-exponent format RGB9E5, and vertices whose 32-bit integers the shader reads as floats.
- A shader may choose between two textures that it keeps in variables. Such shaders were refused before.

### What changed

- `XeGfxAccel 0.9.36`: the kernel can learn of each GPU job that writes a shared surface, and `IOSurfaceLock` can wait for it, for at most 2.5 seconds. This is **off by default** (`debug.nvaccel_lock_wait=0`), see Known limits. It is meant for programs that read a shared picture right after the GPU drew into it, and for pictures that the GPU can use only as a copy (4:2:2 formats, and row sizes that are no multiple of a pixel). In 360 random sequences with such copies r114 got 197 wrong. r115 got none wrong with a stand-in for the kernel part. This was not measured with the kernel part itself.
- `XeGfx 0.0.74`: new code that gives idle graphics memory back to macOS in a memory shortage. **It does nothing yet**, see Known limits. Five LinuxKPI functions gave wrong answers without a message, for example success after a GPU hang. The build stops when FreeBSD's headers are not the revision that was checked.
- Metal driver: the smallest mip levels of BC5 3D textures no longer read as 0 (with Mesa), edges of compressed textures and 16-bit depth can be copied, a vertex function can write draw commands, and the handlers of a command buffer that is dropped without a commit run once.
- Metal driver: vertex attributes that the fixed vertex fetch cannot load (stride or offset beyond the Vulkan limits, a format without vertex support) are loaded by the vertex shader. An attribute that is declared and never read no longer needs a buffer.
- Metal driver: images that are copies of a surface are asked again right before the GPU gets the work, in the order of the queues. This happens only while the lock wait is on.
- Translator: null pointers in comparisons, after merges and after a reload, one address table for all buffer arguments, and textures that a select or a phi chooses.
- Mesa: at most six levels in one mip tail for 3D images of 16-byte texels with Tile64, and three repairs of AV1 encode sizes.
- Video encoder: AV1 sizes off the 8-pixel grid.

### Known limits

- **Leave `debug.nvaccel_lock_wait` at 0.** While the wait is on, `NVResource::gartEvent()` in `kexts/XeGfxAccel/accel/nvrm-accel.cpp` retains and releases a resource of IOAcceleratorFamily2 without the accelerator lock. The count of that class is not atomic, so it can go wrong, and the resource is freed while WindowServer still uses it. This fits the kernel panic of 1 January 2027, a page fault in `IOAccelDisplayPipeTransaction2::set_transaction_args`. `nvXeLockCacheDone()` has a similar fault: it can give back the last reference of a device cache without that lock. The cause comes from the panic report and from reading the code. The panic was not repeated. r117 has the repair.
- With the wait off, a program that reads a shared picture right after the GPU drew into it can still get the old picture, as in r114.
- With the wait on, a reader may not wait for a picture that the GPU itself chooses to write (draw commands made on the GPU). A program that loses track of 3 jobs is no longer waited for, and after 9 such jobs the wait is off for the whole Mac until the next restart.
- Idle graphics memory does not go back in a memory shortage. `xg_vm_x_memory_level()` in `shim/src/xnu/xg_vm.cpp` reads `kern.memorystatus_vm_pressure_level`, and the macOS kernel refuses that number to a kext (it has no `CTLFLAG_KERN`). So the driver never sees a shortage. In a test on the ThinkBook macOS reported a shortage for 14 seconds and nothing was given back. IOAcceleratorFamily2 uses `mach_vm_pressure_level_monitor()` for this. r117 has the repair.
- Two 4:2:2 images on one surface can still give old pixels.
- A pointer to a constant table inside a shader is still refused.

## ThinkBook r114 — XeGfx 0.0.73, XeGfxAccel 0.9.35, XeGfxIntelFB 0.9.71, Metal driver, translator, Mesa and video encoder

This is the r114 source. It was installed on the ThinkBook on 31 December 2026 on top of r113. The check script reported no fault, and sound, sleep, touchpad, Bluetooth, HDMI and restart worked in a test by hand. Headphones were not tried. Three window tests on battery, in Lenovo's Quiet mode, gave 90, 90 and 81 frames per second.

### What you notice

- WebGPU multisample masks work, and RealityKit keeps textures that r113 dropped.
- OpenGL geometry shaders and transform feedback run on the GPU.
- Programs can run with Metal's debug layer, shader validation and frame capture.
- Video encoding follows the requested bit rate better. The first 4K frame takes 0.1 s (0.9 to 1.4 s before). HDR10 and HLG information, low latency with temporal layers and several sessions at once work. 4K H.264 ran at 104 and HEVC at 105 frames per second.
- 10-bit AV1 encoding is right.
- A program that is killed no longer leaves GPU sessions open.

### What changed

- Metal driver: a refused shader is simplified with LLVM and tried again, arguments decided by function constants, indexed compute stage input, and event waits with a time limit (a wait that runs out still does not end by itself).
- Translator: threadgroup records byte by byte, `[[index(n)]]` and `[[id(n)]]`, `[[primitive_id]]` written by a vertex function. Of 18,933 test shaders none was lost and 8 more are accepted.
- Mesa: about 180 repairs from later Mesa versions, 25 of them rewritten by hand for this tree.
- Video encoder: new rate control, right level, bounded waits.
- `XeGfx 0.0.73`: time limits longer than one second are computed right, the GuC always gets the request to refresh its address cache whatever FreeBSD version was used to build (this was the fault on another laptop in issue #42), and waits on fence chains and cancelled tasks end correctly.
- `XeGfxAccel 0.9.35`: a switch for `IOSurfaceLock` to wait for pending GPU writes (off in r114).
- `XeGfxIntelFB 0.9.71`: display timing for tall modes and fixed variable refresh rate, and the cursor waits a whole frame.
- Outside this repository, for this ThinkBook only: `LatSOFAudio 1.6.20`, `VoodooI2C 2.9.2`, `BTLEAdvFixup 0.9.16` and `S0ixStandby 0.5.29`.

## ThinkBook r113 — drivers outside this repository

Nothing in this repository changed. The release was installed on the ThinkBook on 31 December 2026 and holds four drivers of this laptop:

- `BayHubSDXC 1.0.5`: a card that was ejected and swapped while the Mac slept is found at the wake. No real card was tried.
- `IntelISHALS 0.3.5`: the light sensor can no longer hold up sleep for up to 4 seconds, and the first reading after a start or wake arrives at once.
- `ForbiddenItlwm 0.7.3`: repairs for a failed start and for unloading the Wi-Fi driver.
- `MeteorLakeTopo 1.3.16`: it recognises the macOS kernel at the start and does nothing on a kernel that does not match.

## ThinkBook r112 — XeGfx 0.0.72, XeGfxIntelFB 0.9.70, XeGfxAccel 0.9.34, XeGfxAGDC 0.1.6

This is the r112 source. It has passed the host tests and has run on the ThinkBook since 31 December 2026 (macOS 26.7.3). Seen after that restart:

- The four kexts run, and both class checks report `fits`.
- The frame test shows 90 frames per second on the panel and 60 on a 4K TV over HDMI, on battery.
- The TV was unplugged and plugged in again. The link was up about a second later.
- The machine slept and woke three times on battery, each time with the lid closed.

Not tried with this version yet: sleep by itself when idle, a change of the refresh rate, and GT0 only.

The changes come from a review of every kext in this repository. The Metal plugin, the translator and the video components are the same as in r111.

### XeGfx 0.0.72: graphics units and firmware crashes

- Each graphics unit (GT) has its own clock and its own reset count for unanswered TLB invalidations. In 0.0.71 one dead unit could make the driver reset the healthy one and then give it up.
- Requests that follow each other quickly no longer skip the pause between two attempts. Time asleep never counts as silence.
- After a GuC crash, `debug.xegfx_log` shows `GUC_STATUS` in words, the state of the three GuC logs, up to 8 KiB of the crash section and the messages around the place where the GuC stopped reading. The lines start with `GuC log state`, `GuC crash` and `GuC H2G`. The dump is raw data; there is no decoder for it.
- On Meteor Lake the driver reads system memory directly when it records an error. Until now every page went through the aperture, and a GuC that has crashed can hold up each of those pages for 2 seconds.

### XeGfxIntelFB 0.9.70: sleep, brightness, refresh rate and HDMI

- Apple's framebuffer class tells macOS that the Mac must not sleep while the display is on. The driver now leaves that flag out when it registers its power states. No other kext has to edit kernel data for this. A Mac that had no such helper will now sleep when idle.
- Brightness 0 stays 0 over a sleep, without a flash at the wake. A fade to 0 while the panel turns off is not kept.
- A refresh rate that the panel does not confirm is taken back. The driver remembers the attempt in NVRAM until a picture is confirmed, so the next start does not repeat it.
- HDMI at 3840x2160 and 24, 25 or 30 Hz sends the format code that HDMI 1.4 displays expect.
- Stopping the driver while HDMI starts or stops no longer ends the HDMI manager twice.

### XeGfxAccel 0.9.34 and XeGfxAGDC 0.1.6: unknown macOS versions

- Both kexts are built on Apple classes. Before they start, they compare the sizes of those classes with the sizes they were built for. If a macOS version has other sizes, they do not start and the display works without acceleration. The result is in the I/O Registry: `XeGfxAccelLayout` and `XeGfxLayout`.
- XeGfxAccel also stays off when XeGfxAGDC cannot start. Without XeGfxAGDC, WindowServer finds no display for the accelerator.
- XeGfxAGDC counts its pending work under one lock. After it has queued work once, it stays loaded until the next restart.

## ThinkBook r111 — XeGfx 0.0.71, XeGfxIntelFB 0.9.69, XeGfxAccel 0.9.33, translator and video decoder

This is the r111 source. The release was installed on the ThinkBook on 31 December 2026.

Checks after the installation:

- The check script reported no fault after two restarts.
- HDMI: a 3840x2160 TV at 594 MHz came up after a replug and ran for 24 minutes without losing the link. The retry for a display that loses its signal did not run in that time.
- YouTube in WebKit, on mains: 1080p60 lost 1 of 927 frames. 2160p60 lost 4 of 923 in one run and 1 of 923 in the next.

The core driver can skip the separate media graphics unit. The display driver uses the firmware's port table to decide whether to enable HDMI.

### Translator: textures chosen while the shader runs

- A shader could read past its table of sampled textures. The translator uses the driver's texture table for supported array accesses.
- The translator tracks which element of an array a shader selects. It rejects unsupported selections that could address the wrong texture.
- When a shader selects a read/write texture and reads from it, the translator uses the storage image view.
- A fragment shader can choose different textures within a block of 2×2 pixels. If a sample in that block leaves the level implicit, the translator supplies explicit gradients to select the level.

The repository shader tests check texture selection, rejection and the instructions the translator emits.

### XeGfx 0.0.71: memory, hangs and sleep

Off-machine host tests exercise this code without loading the driver or using the GPU.

- The driver holds freed graphics pages until it has proof that the GPU's address cache (TLB) no longer refers to them. That includes page tables and scratch pages. If a failed graphics unit could not be stopped, the driver can return pages without confirmation when too much memory is held or macOS is short of memory.
- If the GuC firmware leaves a TLB invalidation unanswered for four seconds plus the longest engine preemption timeout, the driver can reset the graphics unit. It can act sooner if too much memory is held. Sleep time does not count toward the timeout.
- The first captured GPU hang can write up to 32 KiB of register data to the driver log.
- Re-enabling the GSC interrupt after sleep preserves a pending firmware request.
- Writes to `debug.xegfx_env` replace the override text. The driver's environment lookup falls back to startup defaults for keys absent from the new text.

### XeGfxIntelFB 0.9.69: brightness and HDMI

Off-machine host tests model panel brightness and HDMI recovery without a physical display.

- The driver applies the brightness that macOS sets through `linear-brightness`. Automatic brightness requires a separate ambient light sensor driver.
- A brightness update while the panel is off is saved for when it wakes.
- Above a 340 MHz pixel clock, the driver checks the display's link status. It can resend the link settings or restart the link. It allows at most three automatic restarts per minute and waits longer after repeated failures. It retries requests for the display's EDID, eventually at two-second intervals.
- Before a mode change, the driver checks that the display is connected and that shutdown has not begun. It checks again for a connected display before restarting the link.
- The source includes experimental HDR10 code. It is off by default and has never run on a TV.

Checked on the ThinkBook: when the light sensor went from 0 to 46 lux, the panel level went from 17622 to 36960 (of 65536).

### Video decoder: B frames on web pages

- The decoder responds in decode order for H.264 and HEVC. Holding B frames for display order could stall a caller that waits for each response before sending the next packet.
- A standalone test submits one packet at a time and compares the decoded pictures with Apple's software decoder. It also tests seeking.

Checked after the installation in a WebKit page that uses MediaSource and `requestVideoFrameCallback`, with one H.264 and one HEVC clip with B frames. Each clip made three seeks, which took 4 to 49 ms, and then gave 60 (H.264) and 61 (HEVC) callbacks in about two seconds. With the decoder of r110 the same clips gave at most 1 callback.

### Tests

`XEGFX_HOST_TESTS_REPO_ONLY=1 bash tools/run-host-tests.sh` selects 60 host tests and skips eight that need external sources. The frame timing test runs on its own. If it fails, the runner retries it with a slower test clock.

## ThinkBook r110 — XeGfx 0.0.69, XeGfxIntelFB 0.9.67, translator and Mesa

Installed on 2026-12-30. The first check after the restart passed: both kexts load, the panel runs at 90 Hz, a television runs at 3840x2160 60 Hz, and no GPU hang was recorded. XeGfxAccel and XeGfxAGDC are unchanged.

One process pins a 3 MB buffer right after another process has dropped 146 MB: 38 to 62 ms with r109, 0.9 to 6.2 ms with r110 (12 runs, most near 1.2 ms). Dropped frames in Safari have not been counted again yet.

### XeGfx 0.0.69: memory and locks

These faults were found while looking for the cause of the panic `pmap_recycle_page: page is referenced` in issue #42. None of them is proven to be that cause.

- A mapping in the kernel now keeps its page until the mapping is gone. Before, a page could go back to macOS while the driver still had it mapped. Test: `tools/test_xg_vm_owner.sh`. It runs eight orders of events that go wrong with the old code, then random ones on several threads.
- A request to map RAM that the driver does not own is counted, and the first 16 are logged with their caller. `sysctl debug.xegfx_vm` shows the counters. `debug.xegfx_vm_strict=1` refuses such requests. It is off, because it can only be judged on the running system.
- A TLB flush always gets a new number. Before, the late answer to a flush that had timed out could end the next one too early, and the driver could free memory that the GPU still reached. A flush without an answer is sent a second time.
- `wake_up` wakes all waiting threads, as in Linux. It woke one.
- Three or more threads that lock the same buffers in a circle no longer wait for ever. The rule is that of Linux: the younger one gives way. FreeBSD's `ww_mutex` only finds circles of two.
- A tasklet that is scheduled while it is being enabled is not lost. The old code lost 220 to 380 requests in a stress test on several threads, the new code none.

### XeGfx 0.0.69: a picture that stood still at the start of a video

- A thread that took new graphics memory first gave back everything that any process had closed, and above a limit also unmapped memory that was only idle. In WindowServer the screen stood still meanwhile, for example when Safari changed the quality of a video in its first seconds. Measured on r109: taking 3 MB lasts 1.4 ms, and 39 to 62 ms when another process has just closed 146 MB.
- One worker thread does this now. Others wait for it only when it is far behind, 50 ms at most, and WindowServer 4 ms at most. Test: `tools/test_xg_userptr_worker.sh`.
- The limits for idle memory follow the size of the RAM (1/16 and 1/8) while macOS reports no memory pressure. The fixed limit of 1280 MiB was exceeded all day on 16 GB, so memory in use was unmapped and mapped again every 250 ms.

### XeGfxIntelFB 0.9.67: HDMI

- Displays that do not let the source choose the RGB range get the narrow range (16 to 235) in TV modes, and the driver tells them so. Linux does the same. Before, such a TV could lose detail in the darkest and brightest parts of the picture. Tested on a model of the hardware, not on a TV.
- The EDID parser follows CTA-861 and HDMI more closely: short HDMI Forum blocks, the highest of several data rates, the number of extension blocks (HF-EEODB), and a mode that matches a TV mode only when its sync position and polarity do too.
- The information sent to the TV now has the picture's aspect ratio and only uses mode numbers above 64 for displays that know them. 4096x2160 at 25 Hz has its number (99) too.
- A comparison with the old version on 32,000 made-up displays lost no mode.

### Translator

- The same shader gives the same bytes in every run. One table was read in random order, so two runs could number things differently. The result was correct both times, but caches and comparisons depend on equal bytes.
- Both versions translated 22,656 recorded and generated shaders. 14 results differ, all of them generated tests, and each has the same size as before.
- The 17 integration tests that needed unpublished shaders now use the samples of the repository. The integration programs of the translator pass 224 of 224 on GitHub's Linux machines, and the unit tests pass 3,121 (1 ignored).

### Mesa patch

- `uint(unpack_unorm2x16_to_float(p).x * 65535.0f)` and similar expressions kept only the low 8 bits of the value. A rule of the optimiser used the wrong width.
- A 64-bit shift by -32 was removed as if it did nothing.

## ThinkBook r109 — XeGfxIntelFB 0.9.66, XeGfxAccel 0.9.32, NVMTLDriver r109, XeVADriver

Installed on the laptop on 2026-12-30. This entry covers everything since r107, including r108 from 2026-12-29. XeGfx and XeGfxAGDC are unchanged.

### Drawing into shared surfaces

- Safari canvases and other Core Graphics drawings could miss their last strokes, lose their text or stay empty. Core Graphics draws with the GPU and lets the program read the picture as soon as the driver calls the work "scheduled". Our driver said so at submission. For these calls it now waits until the GPU has finished.
- 103 of 105 canvas tests in WebKit pass with r109. With r108 it was 67. WebKit's own software drawing fails the other two as well, because the test expects a wrong value there.
- 34 of 34 tests that draw into a shared surface with Core Graphics pass. With r108 it was 4 of 29.
- Not repaired: a program that draws into a shared surface with Metal itself, and lets another program read it without waiting for the GPU, can still show the old picture. Test: `tools/metal/shared_surface.m`.

### Video

- Hardware video no longer depends on a list of app names. Programs that are not from Apple use our decoder and encoder in their own process. Apple's programs decode in the system's decoder service, as before, and now get our encoder too. This was tested with our own programs and AirPlay, not with every app.
- AirPlay to a TV stopped at the first picture, because macOS encoded in software. macOS looks for GPU codecs in a bundle that the graphics driver names. `video/xevadriver/` is that bundle, and XeGfxAccel names it (`IOGVACodec`, `IODVDBundleName`). Two sessions with a Samsung TV: macOS dropped 9 to 16 pictures a second in the first one, because its send queue was full. The second reached 51 pictures a second without drops.
- HEVC with Dolby Vision and B pictures could stop after a few pictures. The decoder now hands out the pictures it holds when no more data comes.
- Videos of odd sizes such as 853x479 keep their size. With r108, the H.264 decoder and the HEVC encoder made 854x480 of them.
- The encoder opens the GPU again after it was lost, checks sizes and data rates, and refuses HEVC 4:2:2, which it cannot encode. The Mesa patch brings 14 commits for its video encoder, among them repairs from upstream.

### XeGfxIntelFB 0.9.66

- When the HDMI link is set up again, the picture that arrives at that moment is shown afterwards. Before, the TV kept the old one until something changed. Tested on a model of the hardware only.
- An HDMI output that the firmware had switched on could block HDMI until the next restart.
- `xeintelfb_hdmi=1` tries HDMI on other laptops with the GPU `8086:7D55`. Nobody has tested this. The port must be DDI B, and XeGfx reserves the memory for the second display only on this ThinkBook.
- The display clock is read from the hardware, and a TV that does not answer at once is asked again for 30 seconds.

### XeGfxAccel 0.9.32

- On battery, frames that are late because of the CPU now ask for the minimum CPU clock, also when the video is slower than the display. With the panel at 90 Hz, a 60 fps video in WebKit dropped 15 frames instead of 60 (five pairs of runs). The clock is set by `MeteorLakeTopo`, which is not published here.
- Not repaired: with the panel at 60 Hz, or at the start of a video, Safari still drops frames on battery. Chrome does not.
- `debug.nvaccel_lock_wait=1` lets a CPU lock on a surface wait for the GPU in the kernel. It is off and was never tried.

### NVMTLDriver r109

- A shader can write textures that it picks at run time from an argument buffer (`args[i].tex.write()`). Before, the pipeline was refused. Up to 8,192 textures per app can be written this way. Test: `tools/metal/write_chosen.m`, 48 of 48.
- Core Image kernels with a sampler and a value work, samplers accept an infinite `lodMaxClamp`, and OpenGL logic operations such as XOR are drawn.
- Reading outside a texture with a transparent border gives alpha 1 for formats without alpha, such as R8 and RG8.
- Programs compile less at their first draw: no variant for a threadgroup size that nobody runs, and kernels with built-in sampler states are kept in the shader store.

### Translator

- Textures and samplers in arrays of structs inside an argument buffer translate, at constant and computed places.
- Kernels with an argument such as `threadgroup Struct *g [[threadgroup(0)]]` were refused or read the wrong row. All versions from r100 to r107 had this fault.
- Members of packed structs, and arrays or vectors inside an array of structs, are read and written at the right place. Test: `tools/metal/packed.m`, 64 of 64.
- A vertex shader of Firefox lost 2 of its 17 texture reads. A texture that cannot be found is now an error, not a read of zero.
- 3,119 unit tests and 134 wrapper tests pass, and 222 of 239 integration tests. The others need sample shaders that cannot be published.

### Building

- A fresh clone could not build XeGfx. Two links in `shim/fbsd` pointed into a folder of our laptop, and the build script keeps links that exist. The links are gone from the repository, and `harness/score.py` makes them for your sources.

### Known faults, repaired in r110

- The core kext gives a TLB flush the number of the one before it. When a flush times out, its late answer can end the next flush too early, and memory may be used again while the GPU still reaches it. Linux takes a new number each time. This laptop logged one timeout on 2026-12-30. FreeBSD's `xa_alloc_cyclic` has the same fault.
- `wake_up` in the core kext wakes one waiting thread instead of all. FreeBSD's version has the same fault.
- Three threads that lock the same GPU buffers in a circle wait for each other for ever. FreeBSD's `ww_mutex` finds circles of two threads only.
- A shader that reads a 16-bit `unorm` value and turns it into an integer in one expression, `uint(unpack_unorm2x16_to_float(p).x * 65535.0f)`, keeps only the low 8 bits. A rule in Mesa's optimiser takes the wrong width.

## ThinkBook r107 — XeGfxIntelFB 0.9.62, XeGfxAccel 0.9.28, NVMTLDriver r107

Installed on the laptop on 2026-12-29. This entry covers everything since r106. XeGfx and XeGfxAGDC are unchanged.

### Translator

- A shader that writes a buffer and then reads it through a pointer of another type could get the old value. The module had two variables for that buffer without the mark `Aliased`, so Mesa could move the read in front of the write. A pointer chosen at run time, such as `c ? a : b`, was enough.
- Translation is about twice as fast. The 108 shaders of Notification Center take 45% of the time they took with r106. The output of 45,312 test shaders is the same as before, apart from the new mark in 232 of them.
- 3,046 unit tests and 128 wrapper tests pass, and 210 of 227 integration tests. The other 17 need sample shaders that cannot be published.

### NVMTLDriver r107

- A compute kernel could run with the wrong threadgroup size when its compiled module was missing from the shader store. That happens when the store is full, when the record is damaged, or when another process of the same app holds the lock. The results were wrong and no error was reported. The driver now makes the module again from its source, or skips the dispatch if it cannot. All earlier versions have this fault.
- After an update of the driver, the translator or Mesa, every app had to compile its pipelines again when it wanted to draw. The driver now keeps how each pipeline was asked for and compiles it ahead in the background. It slows down when half of the cores are busy.
- 4x depth targets are resolved in the order in which command buffers run, so a shader no longer reads old values from them. Targets in a heap still have this fault.
- Memory of multisampled targets is reused. A test that asks for new 4x targets all the time needed 62 to 83 ms of CPU time per command buffer. It now needs 9 to 43 ms.
- A kernel with visible functions that comes from the shader store is linked before a variant for another threadgroup size is built.
- New test programs in `tools/metal/`: `ms_mixed.m`, `ms_turn.m`, `many_ids.m` and `lost_module.m`.

### XeGfxIntelFB 0.9.62

- The refresh rates of the built-in panel are offered once the display driver is open. 0.9.61 read the list too early, so System Settings had no rate menu. With 0.9.62, the menu shows 60 and 90 Hz for the laptop panel, and switching works.

### XeGfxAccel 0.9.28

- Motion on the second display also holds the minimum CPU clock. Each display is judged by its own refresh rate.
- On battery, the minimum GPU clock rises step by step while a display misses frames because of the GPU. It falls again when that does not help or is no longer needed.
- `debug.nvaccel_hdmi_missed` counts missed refreshes on the second display.

### Measured after the installation

One run each, with the laptop panel at 90 Hz and a TV at 4K 60 Hz.

| Window | r107, power adapter | r107, battery |
|---|---|---|
| Panel, plain, 400 points | 90 fps | 90 fps |
| Panel, glass, 400 points | 89 fps | 90 fps |
| Panel, glass, 1000 points | 87 fps | 87 fps |
| TV, plain, 1000 points | 59 fps | 58 fps |
| TV, glass, 1000 points | 59 fps | 59 fps |
| TV, blurred, 1900 points | 59 fps | 58 fps |

There was no GPU hang and no lost HDMI picture in the first minutes after the restart.

## ThinkBook r106 — NVMTLDriver r106

Installed on the laptop on 2026-12-28. This entry covers everything since r105. The kexts are those of r105.

### NVMTLDriver r106

Two drawing faults are repaired. Both showed only when command buffers ran in another order than they were encoded.

- Multisampled, depth and stencil targets could show wrong colors or zeros.
- Smaller levels of a texture could show a shrunk copy of level 0 instead of what was drawn into them.

New test programs in `tools/metal/` cover these cases: `first_load.m`, `msaa_order.m`, `mip_fill.m`, `mip_keep.m`, `depth_order.m`, `upload_order.m` and `order_fuzz.m`.

### Translator

- A shader that writes a texture through a handle it computes from an argument buffer is now refused, because the driver has nothing to write through. Before, it got a pipeline that wrote nowhere.
- 19 outdated integration tests are ported to the current output. 3,041 unit tests and 127 wrapper tests pass. 208 of 225 integration tests pass. The other 17 need sample shaders that cannot be published.

### Desktop start script (`config/desktop-on.sh`)

- It now finishes when you run it from Terminal, although restarting WindowServer closes Terminal.
- It waits 15 seconds more for a slow WindowServer, so a slow start no longer counts as a hang.
- When the crash-loop guard has seen a loop, it keeps trying until acceleration is off.

### Built-in panel

XeGfxIntelFB is unchanged (0.9.61). On 2026-12-28 its refresh rate switch ran on the real panel: 90 to 60 Hz and back, twice, with no black screen and no flicker. The rate menu in System Settings did not appear after a restart. The kext reads the list of modes before the display driver is open, gets an empty list and offers only the running rate.

### Measured with r106

All on battery, 2026-12-28.

- Internal panel at 90 Hz, two runs: 88 to 89 fps in a plain window, 87 fps in a glass window of 400 points and 83 to 84 fps in one of 1000 points.
- TV at 4K 60 Hz, one run: 56 fps in a plain window, 55 fps in a glass window and 52 fps in a blurred one. r105 gave 60, 60 and 59 fps on the charger.
- The laptop slept and woke once without a problem. No GPU reset.

## ThinkBook r105 — XeGfx 0.0.67, XeGfxIntelFB 0.9.61, XeGfxAccel 0.9.27, NVMTLDriver r105

Installed on the laptop on 2026-12-28. This entry covers everything since r84. The [README](README.md#test-results) says what was measured on this version.

**Kernel panics.** The laptop had five between 2026-12-24 and 2026-12-27.

| Panic | Cause | State |
|---|---|---|
| 12-24 23:27 | Send queue of the Wi-Fi kext, which is not in this repository | Fixed there |
| 12-25 05:05 and 08:13 | Both in a stackshot that `sandboxd` asked for | Unknown |
| 12-27 10:36 | Packaging error in a local build: `libvulkan_intel.dylib` looked for libdrm under a home directory, WindowServer died at every start and the IOGraphics power watchdog fired | Fixed: the packaging refuses such paths, and XeGfxIntelFB 0.9.54 registers its source in `enableController()` |
| 12-27 23:01 | Most likely the reader lists of RCU and SRCU, see XeGfx 0.0.66 | Fixed, not proven to be this panic |

### XeGfx 0.0.62 to 0.0.67

- 0.0.62: a request for a buffer of 1 GB or more could stop WindowServer for 40 seconds. Lists of more than 64 segments now use `XgSegMemory`, which finds a segment by binary search.
- 0.0.63: quitting an app while the GPU still worked for it kept one CPU core at 100% until that work was done. `signal_pending()` now reports the signal.
- 0.0.64: fixes from Linux: `4cd3c5bdf167`, `d2da6696e0c4`, `1e33f0de5fdc`, `936b73feab5c`, `bd46cece51a3`, `6ca87397aeeb`, `4fe2bd195435`, `eed3de2acf6a`, `2b56757a9a74`, `914a76a9f083`, `a36b5f39809d`, `8f8c07d1eeaa`, `2b95a7db6e0f`, `4d6c45910319`, `e5b93bd6fdb9`.
- 0.0.65: new apps could hang until the next restart. When the clone handler of a `/dev/dri` node returned an error, XNU's devfs kept that node blocked for every process. The kext no longer refuses the lookup.
- 0.0.66: `shim/include/sys/pcpu.h` gave RCU and SRCU the same per-CPU reader list. Each has its own now. The upstream shim had the same code on 2026-12-27.
- 0.0.66: a callout can be drained with preemption off, and a call by number keeps its process's descriptor table (both from [rodgod-rr/XeGfx-intel-drivers](https://github.com/rodgod-rr/XeGfx-intel-drivers)).
- 0.0.67: `i915_request_wait` returns only after its waker is done with the thread. A GPU reset no longer waits forever for a disabled tasklet (FreeBSD `f739d9f46c24`). Shadows of dead threads are reclaimed. Linux `236c9d89ca54` and `ebe162db6558`.
- 0.0.67: two more fixes from rodgod-rr/XeGfx-intel-drivers: `xg_vm` waits for memory without its lock, and `XG_THREAD_ABORTSAFE` has XNU's value.
- 0.0.67: the binary no longer contains paths of the build machine. 0.0.66 had 253.

### XeGfxIntelFB 0.9.48 to 0.9.61

- 0.9.51: after a sleep with dark wakes the screen could stay black with only the cursor. HDMI power changes now follow the order IOGraphics expects.
- 0.9.52: a crash guard refuses one start only. It still gives the console area to `IONDRVFramebuffer`, so the next start has a picture. `-xeintelfboff` does the same.
- 0.9.55 to 0.9.58: HDMI above 340 MHz asks the display whether scrambling is still on and repairs the link by itself. The last picture stays while the link restarts. The kext keeps its last 32 HDMI events; `tools/hdmi-events.py` prints them without `sudo`.
- 0.9.59: the HDMI timer runs only while macOS wants vblank interrupts. The kext checks the panel link after a wake and only reports it (`XIFBEdpWake`).
- 0.9.61: HDMI modes at 59.94 and 23.976 Hz, DVI displays and the HDMI Forum block. The kext reads the EDID again after a short unplug pulse. An EDID block with a wrong checksum no longer costs the other blocks.
- 0.9.61: the kext can offer the refresh rates from the panel's EDID, but shows one rate until a trial was confirmed. This has only run in host tests.
- 0.9.61 contains HDR10 code that is compiled out (`XIFB_HDR`), because XeGfxAccel cannot draw HDR frames yet.

### XeGfxAccel 0.9.23 to 0.9.27

- 0.9.25: the last frame of a movement is no longer dropped when the GPU is late. Single short jobs on battery no longer raise the GPU clock.
- 0.9.26: a frame is reported as done when it is on the screen, so WindowServer uses three buffers instead of waiting for the one being shown. `debug.nvaccel_xeflip_pipe=1` goes back to the old way.
- 0.9.27: a refused frame waits for the frame before it. GPU marks survive mode changes and sleep. The kext measures the refresh rate itself if the display driver does not publish it. `debug.nvaccel_drrs_set` is gone.

### NVMTLDriver r87 to r105

- Protected video in Chrome (Widevine L3) no longer leaves an HDMI display black.
- OpenGL apps no longer freeze while a surface is marked as in use.
- Argument buffers with arrays of textures, pointers and samplers work. MPSGraph `matmul`, `cumulativeSum`, `sort` and `argsort` give correct results.
- Shader stages: tessellation, mesh shaders, raster order groups, barycentric coordinates and 32-wide SIMD groups work.
- Also new: several viewports, 3D textures with mip levels, dynamic libraries, and patches and meshes in indirect command buffers.
- Of the image analysis functions of macOS (Vision), the 24 tested ones run on the GPU. An older local build could hang the GPU in face detection.
- Separate depth and stencil textures are drawn correctly, also multisampled. Before this, some format pairs lost their stencil texture.
- IOSurface memory and private textures are listed only with the command buffers that use them. A test with 1,500 live surfaces and 20 in use went from 9.92 to 1.09 million CPU instructions and from 2.40 to 0.24 ms of kernel time per command buffer.
- Small textures reuse memory and always start as zeros.
- The shared shader store locks one record at a time. macOS had stopped widgets that were suspended while they held the lock. A store that is more than half full is no longer emptied.

### Translator, Mesa and video

- Translator: see [FORK.md](translator/FORK.md) for the list of changes.
- Mesa: 16 wrong-code errors in NIR and the Intel compiler are repaired here, and fixes from later Mesa versions are included. None of our repairs has been sent to Mesa yet. See the [patch notes](userland/patches-fork/README.md).
- `libxevdec`: a VP9 or AV1 stream that changes its picture size keeps playing when the app keeps its session. Before this, 20 of 30 and 10 of 20 frames were lost in two test streams.

### Scripts and tests

- `config/desktop-on.sh`: the crash guard counts every start of WindowServer and ends a hung `loginwindow`. Three later repairs are not on the laptop yet: the script survives the end of Terminal, a slow start does not count as a crash, and the guard keeps trying until the GPU path is off.
- New: `tools/run-host-tests.sh` runs the 45 host tests. They need neither a GPU nor `sudo`. `tools/metal/` has 42 test programs for the Metal driver.
- The translator's integration tests were run again: 187 pass and 36 fail. `translator/FORK.md` lists them.

## ThinkBook r84 — XeGfx 0.0.61, XeGfxIntelFB 0.9.48, NVMTLDriver r80, native video decoder

Running on the laptop unless an entry says otherwise.

- XeGfx 0.0.61: the driver writes the media ring tail and GuC descriptors with `movnti` instead of a cached store plus `clflush`. It flushes the ring commands before the new tail is visible. The old order could run a VP9 frame twice and corrupt the picture until the next keyframe. The replay test went from 4 bad frames in 24,000 to 0 in 24,000.
- XeGfx 0.0.61: `taskqueue_free` waits for workers that have not started yet. A late MEI resume timer no longer undoes a new suspend. After a failed stage 1, the kext refuses to run that stage again or unload.
- XeGfxAccel 0.9.22 (new build, same version): asks `MeteorLakeTopo` to keep the P-cores at 3 GHz or more while the panel is animating. `debug.nvaccel_cpu_floor_mhz=0` turns this off. A 90 Hz Metal test window went from 84.2 fps with 7.8% late frames to 88.7 and 89.3 fps with 1.0% and 0.5% late frames. `MeteorLakeTopo` is a separate kext and is not published here.
- NVMTLDriver r80: a command buffer marks the IOSurfaces it reads as in use until the GPU is done. Before this, a pixel buffer pool could hand a frame back to the video decoder while the GPU was still reading it (60 of 60 test frames, now 0 of 60).
- NVMTLDriver r80: sandboxed apps such as Photos, Maps and Notes can create their shader cache folder. A `sandbox_check` call refused every path that did not exist yet.
- libxevdec: new decoder for H.264, HEVC, VP9 and AV1 that calls Vulkan Video directly and replaces FFmpeg. See the [decoder notes](video/xevdec/native/README.md).
- XeVEnc: the decoder registers it inside each app, because macOS skips ad-hoc signed encoder plug-ins. It accepts any row stride. It refuses three kinds of size that hang the GPU: HEVC and AV1 with a side of 64 pixels or less, and AV1 with a side that is not a multiple of 8.
- Mesa ANV patch: fixes AV1 superres, the VP9 `LastFrameType` after an intra-only frame, and HEVC pictures with many slices (the video queue did not list every dynamic state buffer).
- `NVMTL_GPU_ACCOUNTING=1` in `config/nvrm610.conf`: Activity Monitor showed 2 to 4% while the GPU was 75 to 90% busy. It now shows 79 to 82% at 77% busy. WindowServer, Safari and video decoding are not counted yet.
- New tools: `nvmtl_prewarm_system_cache.m` builds the shared shader store and `prewarm_vt_transfers.m` adds the VideoToolbox color conversions to it. With a rebuilt store the first conversion took 0.2 s instead of 5.75 s.
- XeGfxIntelFB 0.9.48 (built and host-tested, not yet run on the laptop): if HDMI teardown interrupts an HDCP handshake, the state flags stay set so that teardown can undo the hardware changes. The HDMI vblank timer could stop after a mode switch, and now it keeps polling. The laptop still runs 0.9.47.
- Build fixes: `video/xevdec` and `video/xevenc` included `plugin/` headers through a path that does not exist in this repository, and `build_xegfx.sh` failed on a fresh clone without `out/`.

## ThinkBook r79 — XeGfx 0.0.60, XeGfxIntelFB 0.9.47, XeGfxAccel 0.9.22, XeGfxAGDC 0.1.5

- Move stage-4 framebuffer relocation into XeGfx and add MEI/GSC proxy support. HuC authenticates for all workloads and PXP reports ready. Live HDMI HDCP was disabled (`XIFBHDCPState=0`). HDCP 2.2, Widevine L1 and protected playback remain unverified.
- Raise the HDMI clock limit to 594 MHz and update Pipe B scanout, cache flushing and audio handling. The Samsung UA43BU8000 ran at 4K 60 Hz with separate ThinkBook audio drivers. Routing is fixed to DDI B and gated to `17AA:384C`.
- Update xeflip synchronization and NVMTLDriver 0.1 (local r79) so tiled WindowServer surfaces populate IOSurface memory for HDMI and capture.
- Source only. Two local XeGfxAccel 0.9.22 builds differ. See the [runtime manifest](docs/RUNTIME-MANIFEST.md) for hashes and release limitations.

## Upstream history

Versions are the kext's `CFBundleVersion`. "Booted" means the version ran on the test laptop (Legion 5 15IAX10, Arrow Lake iGPU `8086:7D67`); "built" means it compiled and has not been run. Prereleases with a binary: v0.0.27, v0.0.35, v0.0.36, v0.0.38, v0.0.45, v0.0.46 and v0.0.47.

## 0.0.47 (booted: N-355)

- The stage 2 probe and the later stages find an Intel GPU whose PCI class is 0380 (display, other) as well as 0300. A MUX in discrete mode leaves the iGPU as 0380, so the probe found nothing on those machines (I-125, reported by two testers).
- Stage 4 no longer panics on GPUs older than Meteor Lake. i915 looks up the PCH's ISA bridge there, LinuxKPI names a kobject after that driverless device, whose name is NULL, and `xg_vsnprintf` read the NULL format string. It now prints "(fmt null)" as FreeBSD's kvprintf does (I-124, Alder Lake-P tester report in #3). Meteor Lake and Arrow Lake skip that lookup, which is why our machines never hit it.

## Unreleased (plugin, booted: N-319, N-320)

- Horizontal bands across the desktop while typing or scrolling are gone (I-119). An app's render pass or IOSurface write
  on ANV could still be running when WindowServer composited the surface, so a half-drawn frame reached the screen.
  On Intel, every process except WindowServer now waits at commit for command buffers that render or write an IOSurface.
  Writing 64 to `/Library/GPUBundles/nvmtl/xe-live` turns this off live for A/B tests. N-320: no bands with it on,
  bands within seconds with it off. mtlbench under load stays at 4.6 to 5.0 ms per frame.
- WindowServer waiting for its own command buffers (N-318) and a GPU barrier at the start of each command buffer
  (N-317) did not help; the barrier is still in, `NVMTL_XE_CB_BARRIER=0` turns it off.

## 0.0.46 (booted: N-300 to N-302)

- A userptr page that is being freed is never wired again (I-121). `vm_page_unwire` dropped the last wiring before `vm_page_free` took the run out of the table, so a new hold on the same page could take the count from 0 to 1 in between and `vm_page_free` panicked with "freeing wired page". It happened at the restart that ended N-299 after 5.6 hours under load. The restart that ended N-300, with the desktop live under the same load, did not panic.

The NvGfx `xe` side of the same runs:

- XeGfxIntelFB 0.6 publishes `VRAM,totalMB` on the GPU (3/4 of RAM above 4 GB, the size ANV gives its heap), so System Information shows "VRAM (Dynamic, Max): 24576 MB" on a 32 GB machine instead of the 15 MB firmware framebuffer (N-301). `xeintelfbvram=<MB>` overrides it.
- XeGfxIntelFB 0.7 reads the panel's EDID over eDP AUX A and measures the refresh rate from the pipe's frame counter. The panel gets its real name, size and 165 Hz, macOS applies the same display override it uses on the NVIDIA GPU, and the HiDPI 1280x800 mode is offered (N-302). Scaled sizes larger than half the panel still need the pipe scaler, which is not done yet.
- XeGfxIntelFB 0.8 names the GPU by generation ("Intel Arrow Lake Xe-LPG" for 7D67), and the Metal device on Intel uses the same name (built, not booted).
- Plugin: `NVMTL_XE_UNIFIED=1` in nvrm610.conf makes the Intel device report unified memory. Off by default; N-302 runs WindowServer with it on.
- Plugin: heap textures keep their swizzle and buffers record their memory type, which fixed the flat yellow Dock symbols (I-120). N-298 ran four hours of desktop under load with it.

## 0.0.45 (booted: N-295, N-296)

N-295 (`gtawake=2`) froze 16 minutes into the Intel desktop with the same rendezvous panic, so forcewake is not the I-116 cause. N-296 ran the same build with `xegfx.nvram_trace=0` and the Intel desktop stayed up for the full hour. The trace's NVRAM writes run in SMM on this firmware, where a CPU cannot answer the rendezvous interrupt, so the trace is now the main suspect. Leave it off for desktop runs.


- `xegfx.gtawake=1` holds every GT's wakeref, `=2` also takes forcewake on all domains, so the GT never enters RC6. Off by default. It mirrors what stopped the whole-Mac freezes on another Xe port (I-116). The implementation of `xg_i915_gtawake` is in the NvGfx fork's `gpu/xkpi` overlay.
- `XeGfxGt` in the registry reports `gtawake-gts`.

## 0.0.44 (built, not booted)

- `xegfx.irqoff_check=0` turns off the interrupts-off checker and its 20 ms wakeup, to A/B it against the I-116 freeze. The checker stays on by default.

## 0.0.43 (booted: N-290)

- The interrupts-off watchdog names the CPU and the caller before macOS hits its rendezvous timeout (I-116). On N-290 the Intel desktop stayed up for the 900 s test, the first run to do so since I-116 appeared.

## 0.0.42 (booted: N-289, crashed at about 15 to 20 s with the I-116 rendezvous panic)

- Reverts the blanket rwlock spin from 0.0.40, which caused rendezvous panics (N-287, N-288).
- `xg_map_mmap` takes the lookup lock before `rcu_read_lock` instead, which fixes the sleeping-lock-in-RCU panic on WindowServer's mmap path.

## 0.0.41

- Interrupt and handler counts in `debug.xegfx_spin`, for the N-287 stall.
- XeGfxIntelFB 0.5 names the iGPU so About This Mac shows "Intel Xe Graphics".

## 0.0.40

- rwlocks spin inside critical sections, after WindowServer's mmap-offset lookup blocked under `rcu_read_lock` and panicked (N-286). Reverted in 0.0.42.

## 0.0.39

- Logs why a userptr hold fails (WindowServer execbuffer EFAULT, N-283).
- XeGfxIntelFB 0.3 clears the guard with a zero count.

## 0.0.38 and earlier

See the git history. 0.0.38 rebases syncobj wait deadlines from Darwin's CLOCK_MONOTONIC onto the shim's ktime; 0.0.37 returns `ETIME` for LinuxKPI's `ETIMEDOUT` so Mesa sees `VK_TIMEOUT`.
