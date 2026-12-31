use metal2vulkan::passes::Stage;
use std::ffi::CStr;
use std::os::raw::c_char;
use std::sync::atomic::{AtomicU32, Ordering};

// Every exported function runs inside guarded!: a panic must not unwind through the C ABI (that aborts the host process,
// and the host here is the window server). A panic becomes the function's failure value plus a message in the caller's
// error buffer, and the thread-local settings the next call would inherit are cleared. Do not build this crate with
// panic = "abort": the guard would then do nothing.
fn panic_text(p: &(dyn std::any::Any + Send)) -> String {
    if let Some(s) = p.downcast_ref::<&str>() { (*s).to_string() }
    else if let Some(s) = p.downcast_ref::<String>() { s.clone() }
    else { "unknown panic".to_string() }
}
unsafe fn write_err_text(err: *mut c_char, err_len: usize, msg: &str) {
    if !err.is_null() && err_len > 0 {
        // a whole character: the plugin gets no string at all from cut UTF-8
        let mut n = msg.len().min(err_len - 1);
        while !msg.is_char_boundary(n) { n -= 1; }
        std::ptr::copy_nonoverlapping(msg.as_ptr(), err as *mut u8, n);
        *err.add(n) = 0;
    }
}
fn reset_thread_state() {
    let _ = TG_LEN.try_with(|s| { if let Ok(mut l) = s.try_borrow_mut() { l.fill(0); } });
    let _ = RSC.try_with(|c| c.set(0));
    let _ = STAGE_IN.try_with(|c| c.set(Default::default()));
    let _ = STOP_AFTER.try_with(|c| c.set(0));
    metal2vulkan::stop_after_refusals(0);
    metal2vulkan::reset_retry_thread_state();
}
fn log_stderr(args: std::fmt::Arguments<'_>) {
    use std::io::Write;
    let _ = std::io::stderr().write_fmt(args);
}
fn report_panic(err: *mut c_char, err_len: usize, p: &(dyn std::any::Any + Send)) {
    let msg = format!("translator panic: {}", panic_text(p));
    log_stderr(format_args!("nvmtl_translate: {msg}\n"));
    unsafe { write_err_text(err, err_len, &msg); }
    reset_thread_state();
}
macro_rules! guarded {
    ($fail:expr, $err:expr, $err_len:expr, $body:block) => {
        match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| $body)) {
            Ok(v) => v,
            Err(p) => { report_panic($err, $err_len, &*p); $fail }
        }
    };
}

static CAPS: AtomicU32 = AtomicU32::new(0);
#[no_mangle]
pub extern "C" fn nvmtl_translate_set_caps(caps: u32) { guarded!((), std::ptr::null_mut::<c_char>(), 0usize, { CAPS.store(caps, Ordering::Relaxed); }) }

const NVMTL_TG_MAX: usize = 32;
thread_local! {
    static TG_LEN: std::cell::RefCell<[u32; NVMTL_TG_MAX]> = const {
        std::cell::RefCell::new([0; NVMTL_TG_MAX])
    };
}

#[no_mangle]
pub extern "C" fn nvmtl_translate_set_threadgroup_lengths(lens: *const u32, count: u32) { guarded!((), std::ptr::null_mut::<c_char>(), 0usize, {
    let n = if lens.is_null() { 0 } else { (count as usize).min(NVMTL_TG_MAX) };
    TG_LEN.with(|storage| {
        let mut lengths = storage.borrow_mut();
        lengths.fill(0);
        for i in 0..n {
            lengths[i] = unsafe { *lens.add(i) };
        }
    });
}) }

fn threadgroup_lengths() -> Vec<(u32, u32)> {
    TG_LEN.with(|storage| {
        storage.borrow().iter().enumerate()
            .filter_map(|(i, &v)| (v != 0).then_some((i as u32, v)))
            .collect()
    })
}

// The pipeline's raster sample count, for air.get_num_samples (fragment shaders read it; ANGLE's WebGL shaders do).
// WAS: never set by the driver, so every such shader failed to translate ("requires TransformOptions::raster_sample_count")
// and WebGL pages said the browser has no WebGL. 0 = the plugin did not say: one sample, which is every pipeline without
// MSAA. The plugin can name the real count for an MSAA pipeline with nvmtl_translate_set_raster_sample_count.
thread_local! { static RSC: std::cell::Cell<u32> = const { std::cell::Cell::new(0) }; }
#[no_mangle]
pub extern "C" fn nvmtl_translate_set_raster_sample_count(n: u32) { guarded!((), std::ptr::null_mut::<c_char>(), 0usize, { RSC.with(|c| c.set(n)); }) }
fn apply_rsc(mut o: metal2vulkan::passes::TransformOptions) -> metal2vulkan::passes::TransformOptions {
    if o.raster_sample_count.is_none() {
        let n = RSC.with(|c| c.get());
        o.raster_sample_count = Some(if matches!(n, 1 | 2 | 4 | 8 | 16 | 32 | 64) { n } else { 1 });
    }
    o
}

// The compute pipeline's stage-input layout, for the next translation on this thread. The words are
// [attribute count, (attribute, buffer index, byte offset, MTLAttributeFormat) per attribute,
//  layout count, (buffer index, stride, MTLStepFunction, step rate) per layout,
//  and, when a layout has an indexed step, the index buffer's index and its MTLIndexType]. A malformed or unsupported layout is
// refused (the call returns 0 and nothing is set) rather than half applied; count 0 clears it.
thread_local! { static STAGE_IN: std::cell::Cell<metal2vulkan::passes::KernelStageIn> = std::cell::Cell::new(Default::default()); }
#[no_mangle]
pub extern "C" fn nvmtl_translate_set_kernel_stage_in(words: *const u32, count: u32) -> u32 { guarded!(0, std::ptr::null_mut::<c_char>(), 0usize, {
    use metal2vulkan::passes::{KernelStageIn, StageInAttribute, StageInFormat, StageInIndex, StageInLayout, StageInStep};
    if words.is_null() || count == 0 {
        STAGE_IN.with(|c| c.set(KernelStageIn::default()));
        return 1;
    }
    let w = unsafe { std::slice::from_raw_parts(words, count as usize) };
    let mut out = KernelStageIn::default();
    let mut at = 0usize;
    let mut take = |n: usize| { let s = w.get(at..at + n); at += n; s };
    let Some(&[na]) = take(1) else { return 0 };
    if na as usize > out.attributes.len() { return 0; }
    for i in 0..na as usize {
        let Some(&[attribute, buffer_index, offset, fmt]) = take(4) else { return 0 };
        let Some(format) = StageInFormat::from_metal(fmt) else { return 0 };
        out.attributes[i] = Some(StageInAttribute { attribute, buffer_index, offset, format });
    }
    let Some(&[nl]) = take(1) else { return 0 };
    if nl as usize > out.layouts.len() { return 0; }
    for i in 0..nl as usize {
        let Some(&[buffer_index, stride, step, rate]) = take(4) else { return 0 };
        let step = match (step, rate) {
            (0, _) => StageInStep::Constant, (5, _) => StageInStep::GridX, (6, _) => StageInStep::GridY,
            // Apple documents no meaning of a step rate for the indexed steps, so only the plain one is taken
            (7, 0 | 1) => StageInStep::GridXIndexed, (8, 0 | 1) => StageInStep::GridYIndexed, _ => return 0,
        };
        out.layouts[i] = Some(StageInLayout { buffer_index, stride, step, rate: rate.max(1) });
    }
    if out.layouts.iter().flatten().any(|l| matches!(l.step, StageInStep::GridXIndexed | StageInStep::GridYIndexed)) {
        let Some(&[buffer_index, index_type @ (0 | 1)]) = take(2) else { return 0 };
        out.index = Some(StageInIndex { buffer_index, wide: index_type == 1 });
    }
    STAGE_IN.with(|c| c.set(out));
    1
}) }

/// A compute pipeline's stage-in layout, written by the plugin as the last line of the AIR so that every cache keyed on
/// the text is keyed on the layout too: "; nvmtl.stage_in <the words of nvmtl_translate_set_kernel_stage_in>".
struct StageInScope;
impl StageInScope {
    fn from_air(ll: &str) -> Result<Option<Self>, String> {
        let Some((_, line)) = ll.rsplit_once("\n; nvmtl.stage_in ") else { return Ok(None) };
        let words: Vec<u32> = line.split_ascii_whitespace().map_while(|w| w.parse().ok()).collect();
        if nvmtl_translate_set_kernel_stage_in(words.as_ptr(), words.len() as u32) != 1 {
            return Err("this compute stage_in layout is not supported: up to 31 attributes with constant or thread-position-x/y \
                        step functions, indexed or not, are".into());
        }
        Ok(Some(StageInScope))
    }
}
impl Drop for StageInScope {
    fn drop(&mut self) {
        STAGE_IN.with(|c| c.set(Default::default()));
    }
}

fn apply_tg(mut o: metal2vulkan::passes::TransformOptions) -> metal2vulkan::passes::TransformOptions {
    o = apply_rsc(o);
    o.kernel_stage_in = STAGE_IN.with(|c| c.get());
    // Bit 2 is an explicit guarantee from the plugin: no rate map can be created or bound.
    o.no_rasterization_rate_maps = CAPS.load(Ordering::Relaxed) & 4 != 0;
    // Bit 3: the plugin reserved heap slots 1..5 for typed dummies, so a null resource id may be redirected to them.
    o.typed_dummy_slots = CAPS.load(Ordering::Relaxed) & 8 != 0;
    // Bit 4: the device multiplies 16x8 tiles of half (NVIDIA; Meteor Lake has no systolic array and offers no size).
    o.no_cooperative_matrices = CAPS.load(Ordering::Relaxed) & 16 == 0;
    // Bit 5: the plugin's heap (set 2) has storage images and texel buffers at bindings 2, 3 and 4 besides 0 and 1.
    o.no_bindless_storage = CAPS.load(Ordering::Relaxed) & 32 == 0;
    for (index, length) in threadgroup_lengths() {
        match o.with_threadgroup_memory_length(index, length) {
            Ok(next) => o = next,
            Err(e) => { log_stderr(format_args!("nvmtl_translate: threadgroup index {index} length {length} refused: {e}\n")); break; }
        }
    }
    o
}

fn formatless_options_from_indices(
    idx: &[usize],
    caps: u32,
) -> Option<metal2vulkan::passes::TransformOptions> {
    if idx.is_empty() { return None; }
    use metal2vulkan::reflect::{RuntimeStorageImageCapabilities as C, RuntimeStorageImageFormat as F, RuntimeStorageImageState as S};
    let mut o = metal2vulkan::passes::TransformOptions::default();
    let state = S { format: F::Bgra8Unorm, capabilities: C { storage_image: true, storage_image_atomic: false,
        read_without_format: caps & 1 != 0, write_without_format: caps & 2 != 0 } };
    for &i in idx { if let Some(s) = o.runtime_storage_image_states.get_mut(i) { *s = Some(state); } }
    Some(o)
}

fn formatless_options_from_reflection(
    refl: &metal2vulkan::reflect::ShaderReflection,
    caps: u32,
) -> Option<metal2vulkan::passes::TransformOptions> {
    use metal2vulkan::reflect::{ResourceAccess as A, ResourceKind as K};
    let mut idx: Vec<usize> = refl.bindings.iter().filter(|b| {
        (b.kind == K::StorageImage || (matches!(b.kind, K::TextureArray | K::EmbeddedArgBufferTexture) && b.access == Some(A::Storage)))
            && b.texture_shape.as_ref().is_some_and(|t| matches!(t.component, metal2vulkan::meta::TextureComponent::Float))
    }).filter_map(|b| usize::try_from(b.metal_index).ok()).collect();
    idx.sort_unstable(); idx.dedup();
    formatless_options_from_indices(&idx, caps)
}

fn formatless_options(ll: &str, st: Stage, caps: u32) -> Option<metal2vulkan::passes::TransformOptions> {
    let idx = metal2vulkan::float_storage_image_indices(ll, st);
    formatless_options_from_indices(&idx, caps)
}
// The translator recurses over the shader's structure, and nvmtl_translate runs on the caller's thread: a secondary
// thread of an application has a 512 KB stack, which a large shader can exhaust (a SIGSEGV or an EXC_GUARD report inside
// the translator, with the application's own crash handler running on top of it). The work therefore runs on a thread
// made for it with a large stack, and a Rust panic comes back as an error instead of unwinding into the caller. The
// per-thread settings the plugin made before the call (threadgroup lengths, sample count, stage_in) are copied over.
// The stack is address space only; pages are touched as the recursion goes deep.
const TRANSLATE_STACK_BYTES: usize = 256 << 20;
const MAX_POOLED_WORKERS: usize = 8;
const WORKER_IDLE_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(30);
const WORKER_RETIRE_INPUT_BYTES: usize = 256 * 1024;
const WORKER_MAX_JOBS: u32 = 64;

struct CallerSettings { tg: [u32; NVMTL_TG_MAX], rsc: u32, stage_in: metal2vulkan::passes::KernelStageIn, stop_after: u32 }

fn caller_settings() -> CallerSettings {
    CallerSettings {
        tg: TG_LEN.with(|s| *s.borrow()),
        rsc: RSC.with(|c| c.get()),
        stage_in: STAGE_IN.with(|c| c.get()),
        stop_after: STOP_AFTER.with(|c| c.get()),
    }
}

fn install_settings(c: &CallerSettings) {
    TG_LEN.with(|s| *s.borrow_mut() = c.tg);
    RSC.with(|r| r.set(c.rsc));
    STAGE_IN.with(|s| s.set(c.stage_in));
    STOP_AFTER.with(|s| s.set(c.stop_after));
    metal2vulkan::stop_after_refusals(c.stop_after as usize);
}

// For a caller that can simplify a refused module itself: the translations on this thread end after this many refused
// attempts (0: they try everything, as before). It stays set until the caller changes it.
thread_local! { static STOP_AFTER: std::cell::Cell<u32> = const { std::cell::Cell::new(0) }; }
#[no_mangle]
pub extern "C" fn nvmtl_translate_stop_after(refusals: u32) { guarded!((), std::ptr::null_mut::<c_char>(), 0usize, {
    STOP_AFTER.with(|c| c.set(refusals));
    metal2vulkan::stop_after_refusals(refusals as usize);
}) }

thread_local! {
    static ON_LARGE_STACK_BYTES: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

struct XlateJob {
    invoke: unsafe fn(*mut ()),
    ctx: *mut (),
    settings: CallerSettings,
}
// Safety: `ctx` points to a caller stack frame that stays pinned while `on_large_stack`
// synchronously waits for `WorkerState::Done(_)`, and `F`/`R` are `Send`.
unsafe impl Send for XlateJob {}

enum WorkerState {
    Idle,
    Busy(XlateJob),
    Done(Result<(), String>),
    Exited,
}

struct PooledWorker {
    pid: u32,
    jobs: u32,
    slot: std::sync::Arc<(std::sync::Mutex<WorkerState>, std::sync::Condvar)>,
}

struct ProcessPool {
    pid: u32,
    workers: std::sync::Mutex<Vec<PooledWorker>>,
}

static ACTIVE_POOL: std::sync::atomic::AtomicPtr<ProcessPool> =
    std::sync::atomic::AtomicPtr::new(std::ptr::null_mut());
static ATFORK_REG: std::sync::Once = std::sync::Once::new();

#[cfg(test)]
static WORKER_SPAWNS: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

unsafe extern "C" fn atfork_child() {
    // Async-signal-safe: detach any parent-owned pool (whose mutex may be held by a
    // parent thread that does not exist in the forked child).
    ACTIVE_POOL.store(std::ptr::null_mut(), Ordering::SeqCst);
}

unsafe extern "C" fn drain_worker_pool_atexit() {
    let ptr = ACTIVE_POOL.load(Ordering::Acquire);
    if ptr.is_null() {
        return;
    }
    let pool = &*ptr;
    if pool.pid != std::process::id() {
        return;
    }
    if let Ok(mut workers) = pool.workers.try_lock() {
        let pid = std::process::id();
        for worker in workers.drain(..) {
            if worker.pid != pid {
                continue;
            }
            let (mtx, cv) = &*worker.slot;
            if let Ok(mut st) = mtx.try_lock() {
                if matches!(*st, WorkerState::Idle) {
                    *st = WorkerState::Exited;
                    cv.notify_one();
                }
            }
        }
    }
}

fn worker_pool() -> &'static std::sync::Mutex<Vec<PooledWorker>> {
    ATFORK_REG.call_once(|| unsafe {
        extern "C" {
            fn pthread_atfork(
                prepare: Option<unsafe extern "C" fn()>,
                parent: Option<unsafe extern "C" fn()>,
                child: Option<unsafe extern "C" fn()>,
            ) -> std::os::raw::c_int;
            fn atexit(cb: unsafe extern "C" fn()) -> std::os::raw::c_int;
        }
        let _ = pthread_atfork(None, None, Some(atfork_child));
        let _ = atexit(drain_worker_pool_atexit);
    });
    let pid = std::process::id();
    loop {
        let ptr = ACTIVE_POOL.load(Ordering::Acquire);
        if !ptr.is_null() {
            let pool = unsafe { &*ptr };
            if pool.pid == pid {
                return &pool.workers;
            }
        }
        let fresh = Box::into_raw(Box::new(ProcessPool {
            pid,
            workers: std::sync::Mutex::new(Vec::with_capacity(MAX_POOLED_WORKERS)),
        }));
        match ACTIVE_POOL.compare_exchange(ptr, fresh, Ordering::AcqRel, Ordering::Acquire) {
            Ok(_) => return unsafe { &(*fresh).workers },
            Err(_) => {
                unsafe { drop(Box::from_raw(fresh)); }
            }
        }
    }
}

fn run_worker_loop(slot: std::sync::Arc<(std::sync::Mutex<WorkerState>, std::sync::Condvar)>) {
    ON_LARGE_STACK_BYTES.with(|c| c.set(TRANSLATE_STACK_BYTES));
    let keeping = small_blocks::Keeping::start();
    // the plugin asks for a shader's reflection right after its translation, and the same worker serves both
    metal2vulkan::keep_parse_cache(true);
    let (mtx, cv) = &*slot;
    loop {
        let job = {
            let mut st = mtx.lock().unwrap_or_else(|e| e.into_inner());
            let mut deadline: Option<std::time::Instant> = None;
            loop {
                match std::mem::replace(&mut *st, WorkerState::Idle) {
                    WorkerState::Busy(job) => break job,
                    WorkerState::Idle => {
                        let now = std::time::Instant::now();
                        let dl = *deadline.get_or_insert_with(|| now + WORKER_IDLE_TIMEOUT);
                        if now >= dl {
                            *st = WorkerState::Exited;
                            return;
                        }
                        let (guard, timeout) = cv
                            .wait_timeout(st, dl.saturating_duration_since(now))
                            .unwrap_or_else(|e| e.into_inner());
                        st = guard;
                        if timeout.timed_out() && matches!(*st, WorkerState::Idle) {
                            *st = WorkerState::Exited;
                            return;
                        }
                    }
                    WorkerState::Done(r) => {
                        *st = WorkerState::Done(r);
                        st = cv.wait(st).unwrap_or_else(|e| e.into_inner());
                    }
                    WorkerState::Exited => return,
                }
            }
        };

        let outcome = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            install_settings(&job.settings);
            unsafe { (job.invoke)(job.ctx) };
        }));
        reset_thread_state();
        keeping.trim();
        let status = match outcome {
            Ok(()) => Ok(()),
            Err(p) => Err(format!("the translator panicked: {}", panic_text(&*p))),
        };

        let mut st = mtx.lock().unwrap_or_else(|e| e.into_inner());
        *st = WorkerState::Done(status);
        cv.notify_one();
    }
}

fn dispatch_to_worker(job: XlateJob) -> Result<PooledWorker, String> {
    let mut job = Some(job);
    let cur_pid = std::process::id();
    loop {
        let candidate = {
            let mut pool = worker_pool().lock().unwrap_or_else(|e| e.into_inner());
            pool.pop()
        };
        let Some(worker) = candidate else { break };
        if worker.pid != cur_pid {
            // Inherited across fork(): parent thread no longer exists; discard without waiting.
            continue;
        }
        let (mtx, cv) = &*worker.slot;
        let mut st = mtx.lock().unwrap_or_else(|e| e.into_inner());
        if matches!(*st, WorkerState::Idle) {
            *st = WorkerState::Busy(job.take().unwrap());
            cv.notify_one();
            drop(st);
            return Ok(worker);
        }
        // Worker timed out and exited while sitting in the idle pool; discard and try next.
    }

    let slot = std::sync::Arc::new((
        std::sync::Mutex::new(WorkerState::Busy(job.take().unwrap())),
        std::sync::Condvar::new(),
    ));
    let worker_slot = std::sync::Arc::clone(&slot);
    std::thread::Builder::new()
        .name("nvmtl-translate".into())
        .stack_size(TRANSLATE_STACK_BYTES)
        .spawn(move || run_worker_loop(worker_slot))
        .map_err(|e| format!("could not start the translation thread: {e}"))?;
    #[cfg(test)]
    WORKER_SPAWNS.fetch_add(1, Ordering::Relaxed);
    Ok(PooledWorker { pid: cur_pid, jobs: 0, slot })
}

fn finish_worker_job(mut worker: PooledWorker, retire: bool) -> Result<(), String> {
    let cur_pid = std::process::id();
    if worker.pid != cur_pid {
        return Err("translation worker belonged to a parent process before fork".into());
    }
    let status = {
        let (mtx, cv) = &*worker.slot;
        let mut st = mtx.lock().unwrap_or_else(|e| e.into_inner());
        loop {
            match std::mem::replace(&mut *st, WorkerState::Done(Ok(()))) {
                WorkerState::Done(status) => break status,
                other => {
                    *st = other;
                    st = cv.wait(st).unwrap_or_else(|e| e.into_inner());
                }
            }
        }
    };

    worker.jobs = worker.jobs.saturating_add(1);
    let post_pid = std::process::id();
    // Decide whether to return the worker to the bounded idle pool or retire it immediately.
    // Retire after oversized inputs or periodic job cap so faulted 256 MiB stack pages are reclaimed.
    let mut pool = worker_pool().lock().unwrap_or_else(|e| e.into_inner());
    pool.retain(|w| {
        if w.pid != post_pid {
            return false;
        }
        let (mtx, _) = &*w.slot;
        match mtx.try_lock() {
            Ok(st) => !matches!(*st, WorkerState::Exited),
            Err(_) => true,
        }
    });
    let keep = !retire
        && worker.pid == post_pid
        && worker.jobs < WORKER_MAX_JOBS
        && pool.len() < MAX_POOLED_WORKERS;
    {
        let (mtx, cv) = &*worker.slot;
        let mut st = mtx.lock().unwrap_or_else(|e| e.into_inner());
        *st = if keep { WorkerState::Idle } else { WorkerState::Exited };
        cv.notify_one();
    }
    if keep {
        pool.push(worker);
    }
    status
}

fn on_large_stack_oneshot<R: Send>(stack_bytes: usize, settings: CallerSettings, f: impl FnOnce() -> R + Send) -> Result<R, String> {
    std::thread::scope(|scope| {
        let handle = std::thread::Builder::new()
            .name("nvmtl-translate".into())
            .stack_size(stack_bytes)
            .spawn_scoped(scope, move || {
                ON_LARGE_STACK_BYTES.with(|c| c.set(stack_bytes));
                install_settings(&settings);
                f()
            })
            .map_err(|e| format!("could not start the translation thread: {e}"))?;
        handle.join().map_err(|p| {
            format!("the translator panicked: {}", panic_text(&*p))
        })
    })
}

fn on_large_stack_opt<F, R>(stack_bytes: usize, retire: bool, f: F) -> Result<R, String>
where
    F: FnOnce() -> R + Send,
    R: Send,
{
    let settings = caller_settings();
    if ON_LARGE_STACK_BYTES.with(|c| c.get()) >= stack_bytes {
        return match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
            Ok(v) => Ok(v),
            Err(p) => {
                reset_thread_state();
                Err(format!("the translator panicked: {}", panic_text(&*p)))
            }
        };
    }
    if stack_bytes > TRANSLATE_STACK_BYTES {
        return on_large_stack_oneshot(stack_bytes, settings, f);
    }

    struct JobCtx<F, R> {
        func: Option<F>,
        result: Option<R>,
    }
    unsafe fn invoke_job<F: FnOnce() -> R, R>(ctx: *mut ()) {
        let ctx = &mut *(ctx as *mut JobCtx<F, R>);
        let func = ctx.func.take().expect("translation job closure missing");
        ctx.result = Some(func());
    }
    struct ActiveJobGuard {
        worker: Option<PooledWorker>,
        retire: bool,
    }
    impl Drop for ActiveJobGuard {
        fn drop(&mut self) {
            if let Some(worker) = self.worker.take() {
                let _ = finish_worker_job(worker, self.retire);
            }
        }
    }

    let mut ctx = JobCtx { func: Some(f), result: None };
    let job = XlateJob {
        invoke: invoke_job::<F, R>,
        ctx: (&mut ctx as *mut JobCtx<F, R>).cast(),
        settings,
    };
    let worker = dispatch_to_worker(job)?;
    let mut guard = ActiveJobGuard { worker: Some(worker), retire };
    let status = finish_worker_job(guard.worker.take().unwrap(), retire);
    status?;
    Ok(ctx.result.take().expect("translation job completed without result"))
}

#[cfg(test)]
fn on_large_stack<F, R>(stack_bytes: usize, f: F) -> Result<R, String>
where
    F: FnOnce() -> R + Send,
    R: Send,
{
    on_large_stack_opt(stack_bytes, false, f)
}

fn translate_one(ll: &str, st: Stage) -> Result<Vec<u8>, String> {
    let retire = ll.len() > WORKER_RETIRE_INPUT_BYTES;
    on_large_stack_opt(TRANSLATE_STACK_BYTES, retire, || translate_one_here(ll, st))?
}

/// The module with its function constants set. The last one is kept for the reflection that follows its translation.
fn with_constants<'a>(ll: &'a str, values: &[(u32, Vec<u8>)]) -> Result<std::borrow::Cow<'a, str>, String> {
    use std::borrow::Cow;
    type Last = Option<(String, Vec<(u32, Vec<u8>)>, String)>;
    thread_local! { static LAST: std::cell::RefCell<Last> = const { std::cell::RefCell::new(None) }; }
    let known = LAST.with(|last| match &*last.borrow() {
        Some((from, with, text)) if with == values && from == ll => Some(text.clone()),
        _ => None,
    });
    if let Some(text) = known { return Ok(Cow::Owned(text)); }
    let text = metal2vulkan::specialize_air_function_constants(ll, values).map_err(|e| format!("AIR specialization: {e}"))?;
    LAST.with(|last| *last.borrow_mut() = match &text {
        Cow::Owned(text) if ll.len() <= WORKER_RETIRE_INPUT_BYTES => Some((ll.to_owned(), values.to_vec(), text.clone())),
        _ => None,
    });
    Ok(text)
}

fn translate_one_here(ll: &str, st: Stage) -> Result<Vec<u8>, String> {
    translate_one_retrying_dead_code(ll, st, true)
}

/// A module refused for a pointer no address was found for is translated once more with the blocks that cannot run
/// removed: an optional argument is only touched behind a function constant or a null test. `constants_are_final` is
/// false for the specialization-constant module, which keeps the refusal unless the block is dead for every value.
fn translate_one_retrying_dead_code(ll: &str, st: Stage, constants_are_final: bool) -> Result<Vec<u8>, String> {
    translate_with_last_resorts(ll, constants_are_final, |ll| translate_one_as_written(ll, st))
}

fn translate_with_last_resorts(
    ll: &str, constants_are_final: bool, once: impl Fn(&str) -> Result<Vec<u8>, String>,
) -> Result<Vec<u8>, String> {
    // one parse per distinct text for the whole translation, its retries included
    metal2vulkan::with_parse_cache(|| {
        let ll = &*metal2vulkan::canonical_text_cached(ll);
        let translate = |ll: &str| translate_with_pointer_retry(ll, &once);
        let all = |ll: &str| metal2vulkan::chosen_pointer_bda_retry(ll, translate(ll), translate);
        let chain = |ll: &str| {
            let last = all(ll).or_else(|refusal| {
                if !refused_for_an_untraced_pointer(&refusal) { return Err(refusal) }
                let inlined = metal2vulkan::inline_and_forward_object_fields(ll);
                metal2vulkan::with_dead_branches_removed(constants_are_final, || all(inlined.as_deref().unwrap_or(ll)))
                    .map_err(|_| refusal)
            });
            metal2vulkan::numbered_pointer_retry(ll, last, |ll| { dump_retry_ll(ll); translate(ll) })
        };
        metal2vulkan::matrix_memory_retry(ll, chain(ll), |ll| { dump_retry_ll(ll); chain(ll) })
    })
}

fn refused_for_an_untraced_pointer(refusal: &str) -> bool {
    ["pointer placeholder", "from a pointer merge", "pointer nullness is not tracked", "no address was found for"]
        .iter()
        .any(|reason| refusal.contains(reason))
}

// Keep the same translation options on both attempts. In particular, the
// sampler-specialized path must retain pixel coordinates and A8 outputs.
fn translate_with_pointer_retry(
    ll: &str, translate: impl Fn(&str) -> Result<Vec<u8>, String>,
) -> Result<Vec<u8>, String> {
    match translate(ll) {
        Ok(v) => Ok(v),
        // A future loop-edge pointer load can refer to the same immutable local
        // object field as an earlier load. Before scalar replacement its source
        // is not yet emitted, so pointer-phi construction cannot recover that
        // identity. Inline the helpers and forward only fields whose sole store
        // dominates the reads and whose complete address-use graph is known.
        Err(e) if e.contains("pointer merge storage mismatch")
            || (e.contains("pointer phi") && e.contains("differing structural sources")
                // samplers of an argument buffer chosen with others: no object to forward, but the sampler heap below
                && !(e.contains("sampler operand is a pointer") && metal2vulkan::inline_and_forward_object_fields(ll).is_none())) =>
        {
            let Some(inlined) = metal2vulkan::inline_and_forward_object_fields(ll) else { return Err(e) };
            dump_retry_ll(&inlined);
            translate(&inlined)
                .map_err(|retry| format!("{e}; retry with immutable local pointer fields forwarded: {retry}"))
        }
        // A module whose pointers (a sampler's address in an argument buffer, a threadgroup array's address) reach their use
        // only through a local object's fields gets one retry with its helpers inlined and those fields forwarded, and
        // samplers in argument buffers read from the sampler heap. Only a failure gets here, so a module that translates as
        // written never changes.
        //
        // A sampler in an argument buffer that also holds buffer pointers ("is not a sampler"), or in an array of samplers
        // there ("exact sampler state was not recovered"), fails the same way with no helper to inline: it gets the retry
        // on its text as written, its argument-buffer samplers read from the sampler heap.
        Err(e) if e.contains("sampler operand is a pointer") || e.contains("pointer placeholder")
            || e.contains("missing pointer storage") || e.contains("sampler operand is not a sampler")
            || e.contains("runtime sampler specialization cannot recover an exact state after pointer selection")
            // ANGLE's user main left as a call takes the uniform-buffer pointer as an argument, which the emitter types
            // two ways (#406's "owned IAdd operands", #419; patch by eisda); inlined, the pointer never crosses a call
            || e.contains("owned OpFunctionCall argument type disagrees") || e.contains("owned IAdd operands do not match")
            || (e.contains("owned AccessChain") && e.contains("references undefined id")) =>
        {
            let inlined = metal2vulkan::inline_and_forward_object_fields(ll);
            if inlined.is_none() && !e.contains("sampler operand") { return Err(e) }
            let retry = inlined.as_deref().unwrap_or(ll);
            // NVMTL_DUMP_RETRY_LL=<file>: the retry's input text, to inspect what inlining and forwarding produced
            dump_retry_ll(retry);
            let how = if inlined.is_some() { "with helpers inlined and object fields forwarded" }
                      else { "with argument-buffer samplers from the sampler heap" };
            // The call-crossing failures hold no argument-buffer sampler; in the sampler-heap mode their inlined
            // uniform-buffer read came out as a null constant (#419), so the ordinary translation goes first for them.
            let call_crossing = e.contains("owned OpFunctionCall argument type disagrees")
                || e.contains("owned IAdd operands do not match") || e.contains("references undefined id");
            if call_crossing {
                if let Some(text) = inlined.as_deref() {
                    if let Ok(v) = translate(text) { return Ok(v); }
                }
            }
            metal2vulkan::with_argument_buffer_samplers(|| translate(retry))
                // Forwarding can hand the entry's own [[sampler]] straight to the sample call, the shape Metal's inliner
                // leaves; such a module reads no sampler from an argument buffer, so it gets the ordinary translation.
                .or_else(|e2| match inlined.as_deref() {
                    Some(text) => translate(text).map_err(|e3| format!("{e2}; as ordinary samplers: {e3}")),
                    None => Err(e2),
                })
                .map_err(|e2| format!("{e}; retry {how}: {e2}"))
        }
        Err(e) => Err(e),
    }
}

fn translate_one_as_written_with_formatless(
    ll: &str,
    st: Stage,
    precomputed_formatless: Option<Option<metal2vulkan::passes::TransformOptions>>,
) -> Result<Vec<u8>, String> {
    let caps = CAPS.load(Ordering::Relaxed);
    let formatless = match precomputed_formatless {
        Some(opt) => if caps != 0 { opt } else { None },
        None => if caps != 0 { formatless_options(ll, st, caps) } else { None },
    };
    if let Some(o) = formatless {
        match metal2vulkan::translate_native_no_retry_constructed_with_options(ll, st, apply_tg(o)) {
            Ok(v) => return Ok(v),
            Err(e) => log_stderr(format_args!("nvmtl_translate: formatless storage images refused, falling back: {e}\n")),
        }
    }
    metal2vulkan::translate_native_no_retry_constructed_with_options(ll, st, apply_tg(metal2vulkan::passes::TransformOptions::default()))
}

fn translate_one_as_written(ll: &str, st: Stage) -> Result<Vec<u8>, String> {
    translate_one_as_written_with_formatless(ll, st, None)
}

#[no_mangle]
pub extern "C" fn nvmtl_translate(
    ll: *const c_char, stage: *const c_char, out: *mut *mut u8, out_len: *mut usize,
    err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if ll.is_null() || stage.is_null() || out.is_null() || out_len.is_null() { return -1; }
    let ll = match unsafe { CStr::from_ptr(ll) }.to_str() { Ok(s) => s, Err(_) => { set_err("ll is not utf-8"); return -1; } };
    let _stage_in = match StageInScope::from_air(ll) { Ok(scope) => scope, Err(e) => { set_err(&e); return -1; } };
    let st = match unsafe { CStr::from_ptr(stage) }.to_str() {
        Ok("vertex") => Stage::Vertex, Ok("fragment") => Stage::Fragment, Ok("kernel") => Stage::Kernel,
        _ => { set_err("stage must be vertex|fragment|kernel"); return -1; }
    };
    match translate_one(ll, st) {
        Ok(spv) => {
            let mut b = spv.into_boxed_slice();
            unsafe { *out = b.as_mut_ptr(); *out_len = b.len(); }
            std::mem::forget(b);
            0
        }
        Err(e) => { dump_failed(ll, st, &e); set_err(&e); -1 }
    }
}) }

// A kernel that fails inside an app (Geekbench's OpenCL convolve) cannot be reproduced offline without its AIR.
// NVMTL_DUMP_FAILED_DIR=<dir> writes the input and the error beside it; unset, this costs one env read on failure only.
// The two dump hooks write files named by the environment, so they exist only in debug builds and builds made with
// the diag-dump feature; a release plugin never writes where its environment points.
#[cfg(any(debug_assertions, feature = "diag-dump"))]
fn dump_retry_ll(text: &str) {
    if let Some(path) = std::env::var_os("NVMTL_DUMP_RETRY_LL") { let _ = std::fs::write(path, text); }
}
#[cfg(not(any(debug_assertions, feature = "diag-dump")))]
fn dump_retry_ll(_text: &str) {}
#[cfg(not(any(debug_assertions, feature = "diag-dump")))]
fn dump_failed(_ll: &str, _st: Stage, _e: &str) {}
#[cfg(any(debug_assertions, feature = "diag-dump"))]
fn dump_failed(ll: &str, st: Stage, e: &str) {
    let Some(dir) = std::env::var_os("NVMTL_DUMP_FAILED_DIR") else { return };
    use std::hash::{Hash, Hasher};
    let mut h = std::collections::hash_map::DefaultHasher::new();
    ll.hash(&mut h);
    let base = std::path::Path::new(&dir).join(format!("{:016x}-{:?}", h.finish(), st));
    if let Err(w) = std::fs::write(base.with_extension("ll"), ll).and_then(|_| std::fs::write(base.with_extension("err"), e)) {
        log_stderr(format_args!("nvmtl_translate: NVMTL_DUMP_FAILED_DIR write failed: {w}\n"));
    }
}

#[no_mangle]
pub extern "C" fn nvmtl_translate_free(p: *mut u8, len: usize) { guarded!((), std::ptr::null_mut::<c_char>(), 0usize, {
    if !p.is_null() { unsafe { drop(Box::from_raw(std::slice::from_raw_parts_mut(p, len))); } }
}) }

#[no_mangle]
pub extern "C" fn nvmtl_visible_refs(
    ll: *const c_char, out: *mut *mut u8, out_len: *mut usize, err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if ll.is_null() || out.is_null() || out_len.is_null() { return -1; }
    let ll = match unsafe { CStr::from_ptr(ll) }.to_str() { Ok(s) => s, Err(_) => { set_err("ll is not utf-8"); return -1; } };
    let syms = match metal2vulkan::linked_functions::visible_function_reference_symbols(ll) {
        Ok(v) => v, Err(e) => { set_err(&e); return -1; }
    };
    let json = match serde_json::to_vec(&syms) { Ok(v) => v, Err(e) => { set_err(&e.to_string()); return -1; } };
    let mut b = json.into_boxed_slice();
    unsafe { *out = b.as_mut_ptr(); *out_len = b.len(); }
    std::mem::forget(b);
    0
}) }

#[no_mangle]
pub extern "C" fn nvmtl_link_visible(
    ll: *const c_char, stage: *const c_char,
    syms: *const *const c_char, mods: *const *const c_char, n: usize,
    out: *mut *mut u8, out_len: *mut usize, err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if ll.is_null() || stage.is_null() || out.is_null() || out_len.is_null() { return -1; }
    if n > 0 && (syms.is_null() || mods.is_null()) { return -1; }
    let ll = match unsafe { CStr::from_ptr(ll) }.to_str() { Ok(s) => s, Err(_) => { set_err("ll is not utf-8"); return -1; } };
    let st = match unsafe { CStr::from_ptr(stage) }.to_str() {
        Ok("vertex") => Stage::Vertex, Ok("fragment") => Stage::Fragment, Ok("kernel") => Stage::Kernel,
        _ => { set_err("stage must be vertex|fragment|kernel"); return -1; }
    };
    let mut linkage = metal2vulkan::linked_functions::LinkedFunctionLinkage::default();
    for i in 0..n {
        let (sp, mp) = unsafe { (*syms.add(i), *mods.add(i)) };
        if sp.is_null() || mp.is_null() { set_err("null symbol or module"); return -1; }
        let symbol = match unsafe { CStr::from_ptr(sp) }.to_str() { Ok(s) => s.to_string(), Err(_) => { set_err("symbol is not utf-8"); return -1; } };
        let module_ll = match unsafe { CStr::from_ptr(mp) }.to_str() { Ok(s) => s.to_string(), Err(_) => { set_err("module is not utf-8"); return -1; } };
        linkage.visible_references.push(metal2vulkan::linked_functions::LinkedFunctionReference { symbol, module_ll });
    }
    let linked = match metal2vulkan::specialize_linked_module(ll, st, &linkage) {
        Ok(v) => v, Err(e) => { set_err(&format!("link: {e}")); return -1; }
    };
    let mut v = linked.into_bytes(); v.push(0);
    let mut b = v.into_boxed_slice();
    unsafe { *out = b.as_mut_ptr(); *out_len = b.len(); }
    std::mem::forget(b);
    0
}) }

#[no_mangle]
pub extern "C" fn nvmtl_link_externs(
    ll: *const c_char, mods: *const *const c_char, n: usize,
    out: *mut *mut u8, out_len: *mut usize, err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if ll.is_null() || out.is_null() || out_len.is_null() || (n > 0 && mods.is_null()) { return -1; }
    let ll = match unsafe { CStr::from_ptr(ll) }.to_str() { Ok(s) => s, Err(_) => { set_err("ll is not utf-8"); return -1; } };
    let mut modules = Vec::with_capacity(n);
    for i in 0..n {
        let mp = unsafe { *mods.add(i) };
        if mp.is_null() { set_err("null module"); return -1; }
        match unsafe { CStr::from_ptr(mp) }.to_str() { Ok(s) => modules.push(s.to_string()), Err(_) => { set_err("module is not utf-8"); return -1; } }
    }
    let linked = match metal2vulkan::linked_functions::link_extern_definitions(ll, &modules) {
        Ok(v) => v, Err(e) => { set_err(&format!("extern link: {e}")); return -1; }
    };
    let mut v = linked.into_bytes(); v.push(0);
    let mut b = v.into_boxed_slice();
    unsafe { *out = b.as_mut_ptr(); *out_len = b.len(); }
    std::mem::forget(b);
    0
}) }

#[no_mangle]
pub extern "C" fn nvmtl_lower_mesh(
    ll: *const c_char, entry: *const c_char,
    out_k: *mut *mut u8, out_k_len: *mut usize, out_v: *mut *mut u8, out_v_len: *mut usize,
    layout: *mut u32, err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if ll.is_null() || entry.is_null() || out_k.is_null() || out_k_len.is_null() || out_v.is_null() || out_v_len.is_null() || layout.is_null() { return -1; }
    let ll = match unsafe { CStr::from_ptr(ll) }.to_str() { Ok(s) => s, Err(_) => { set_err("ll is not utf-8"); return -1; } };
    let entry = match unsafe { CStr::from_ptr(entry) }.to_str() { Ok(s) => s, Err(_) => { set_err("entry is not utf-8"); return -1; } };
    let m = match metal2vulkan::mesh_lower::lower_mesh(ll, entry) { Ok(m) => m, Err(e) => { set_err(&e); return -1; } };
    let give = |text: String, o: *mut *mut u8, ol: *mut usize| {
        let mut v = text.into_bytes(); v.push(0);
        let mut b = v.into_boxed_slice();
        unsafe { *o = b.as_mut_ptr(); *ol = b.len(); }
        std::mem::forget(b);
    };
    let l = &m.layout;
    for (i, x) in [l.nv, l.np, l.k, l.vs, l.ps, l.idx_off, l.block, u32::from(l.writes_primitive_id)].into_iter().enumerate() { unsafe { *layout.add(i) = x; } }
    give(m.kernel_ll, out_k, out_k_len);
    give(m.vertex_ll, out_v, out_v_len);
    0
}) }

#[no_mangle]
pub extern "C" fn nvmtl_lower_mesh2(
    obj_ll: *const c_char, obj_entry: *const c_char, ll: *const c_char, entry: *const c_char,
    mode: u32, cap: u32,
    out_o: *mut *mut u8, out_o_len: *mut usize,
    out_k: *mut *mut u8, out_k_len: *mut usize, out_v: *mut *mut u8, out_v_len: *mut usize,
    layout: *mut u32, err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    use metal2vulkan::mesh_lower::*;
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if ll.is_null() || entry.is_null() || out_k.is_null() || out_k_len.is_null() || out_v.is_null() || out_v_len.is_null() || layout.is_null() { return -1; }
    let text = |p: *const c_char, what: &str| -> Result<String, String> {
        if p.is_null() { return Err(format!("{what} is null")); }
        unsafe { CStr::from_ptr(p) }.to_str().map(|s| s.to_string()).map_err(|_| format!("{what} is not utf-8"))
    };
    let ll = match text(ll, "ll") { Ok(s) => s, Err(e) => { set_err(&e); return -1; } };
    let entry = match text(entry, "entry") { Ok(s) => s, Err(e) => { set_err(&e); return -1; } };
    let link = match mode { 0 => Link::Direct, 1 => Link::Object, 2 => Link::Indirect, _ => { set_err("mode must be 0|1|2"); return -1; } };
    if link != Link::Direct && cap == 0 { set_err("a linked mesh needs a threadgroup cap > 0"); return -1; }
    let mut obj: Option<(String, String)> = None;
    let rs = match link {
        Link::Direct => 0,
        Link::Indirect => {
            match payload_len(&ll, &entry) { Ok(0) => {}, Ok(n) => { set_err(&format!("mesh {entry} reads a {n}-byte payload but is drawn without an object stage")); return -1; }, Err(e) => { set_err(&e); return -1; } }
            record_stride(0)
        }
        Link::Object => {
            if out_o.is_null() || out_o_len.is_null() { return -1; }
            let ol = match text(obj_ll, "obj_ll") { Ok(s) => s, Err(e) => { set_err(&e); return -1; } };
            let oe = match text(obj_entry, "obj_entry") { Ok(s) => s, Err(e) => { set_err(&e); return -1; } };
            let op = match payload_len(&ol, &oe) { Ok(n) => n, Err(e) => { set_err(&e); return -1; } };
            let mp = match payload_len(&ll, &entry) { Ok(n) => n, Err(e) => { set_err(&e); return -1; } };
            if mp > op { set_err(&format!("mesh {entry} reads a {mp}-byte payload but object {oe} declares {op}")); return -1; }
            obj = Some((ol, oe));
            record_stride(op)
        }
    };
    let m = match lower_mesh_linked(&ll, &entry, link, rs, cap) { Ok(m) => m, Err(e) => { set_err(&e); return -1; } };
    let o_text = match &obj {
        Some((ol, oe)) => match lower_object(ol, oe, &m.layout, m.tr, rs) { Ok(t) => Some(t), Err(e) => { set_err(&e); return -1; } },
        None => None,
    };
    let give = |text: String, o: *mut *mut u8, ol: *mut usize| {
        let mut v = text.into_bytes(); v.push(0);
        let mut b = v.into_boxed_slice();
        unsafe { *o = b.as_mut_ptr(); *ol = b.len(); }
        std::mem::forget(b);
    };
    let l = &m.layout;
    for (i, x) in [l.nv, l.np, l.k, l.vs, l.ps, l.idx_off, l.block, m.tr, rs, u32::from(l.writes_primitive_id)].into_iter().enumerate() { unsafe { *layout.add(i) = x; } }
    if let Some(t) = o_text { give(t, out_o, out_o_len); }
    give(m.kernel_ll, out_k, out_k_len);
    give(m.vertex_ll, out_v, out_v_len);
    0
}) }

#[no_mangle]
pub extern "C" fn nvmtl_link_runtime(
    ll: *const c_char, stage: *const c_char,
    refs: *const *const c_char, ref_mods: *const *const c_char, nref: usize,
    cands: *const *const c_char, cand_mods: *const *const c_char, ncand: usize,
    out: *mut *mut u8, out_len: *mut usize, err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if ll.is_null() || stage.is_null() || out.is_null() || out_len.is_null() { return -1; }
    if (nref > 0 && (refs.is_null() || ref_mods.is_null())) || (ncand > 0 && (cands.is_null() || cand_mods.is_null())) { return -1; }
    let ll = match unsafe { CStr::from_ptr(ll) }.to_str() { Ok(s) => s, Err(_) => { set_err("ll is not utf-8"); return -1; } };
    let st = match unsafe { CStr::from_ptr(stage) }.to_str() {
        Ok("vertex") => Stage::Vertex, Ok("fragment") => Stage::Fragment, Ok("kernel") => Stage::Kernel,
        _ => { set_err("stage must be vertex|fragment|kernel"); return -1; }
    };
    let pair = |a: *const *const c_char, b: *const *const c_char, i: usize| -> Result<(String, String), String> {
        let (sp, mp) = unsafe { (*a.add(i), *b.add(i)) };
        if sp.is_null() || mp.is_null() { return Err("null symbol or module".into()); }
        let s = unsafe { CStr::from_ptr(sp) }.to_str().map_err(|_| "symbol is not utf-8".to_string())?.to_string();
        let m = unsafe { CStr::from_ptr(mp) }.to_str().map_err(|_| "module is not utf-8".to_string())?.to_string();
        Ok((s, m))
    };
    let mut references = Vec::with_capacity(nref);
    for i in 0..nref {
        match pair(refs, ref_mods, i) {
            Ok((symbol, module_ll)) => references.push(metal2vulkan::linked_functions::LinkedFunctionReference { symbol, module_ll }),
            Err(e) => { set_err(&e); return -1; }
        }
    }
    let mut candidates = Vec::with_capacity(ncand);
    for i in 0..ncand {
        match pair(cands, cand_mods, i) { Ok(p) => candidates.push(p), Err(e) => { set_err(&e); return -1; } }
    }
    let linked = match metal2vulkan::specialize_runtime_table_module(ll, st, references, &candidates) {
        Ok(v) => v, Err(e) => { set_err(&format!("runtime-table link: {e}")); return -1; }
    };
    let mut v = linked.into_bytes(); v.push(0);
    let mut b = v.into_boxed_slice();
    unsafe { *out = b.as_mut_ptr(); *out_len = b.len(); }
    std::mem::forget(b);
    0
}) }

#[no_mangle]
pub extern "C" fn nvmtl_translate_fc(
    ll: *const c_char, stage: *const c_char,
    indices: *const u32, sizes: *const u32, payloads: *const *const u8, n: usize,
    out: *mut *mut u8, out_len: *mut usize,
    err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if ll.is_null() || stage.is_null() || out.is_null() || out_len.is_null() { return -1; }
    if n > 0 && (indices.is_null() || sizes.is_null() || payloads.is_null()) { return -1; }
    let ll = match unsafe { CStr::from_ptr(ll) }.to_str() { Ok(s) => s, Err(_) => { set_err("ll is not utf-8"); return -1; } };
    let _stage_in = match StageInScope::from_air(ll) { Ok(scope) => scope, Err(e) => { set_err(&e); return -1; } };
    let st = match unsafe { CStr::from_ptr(stage) }.to_str() {
        Ok("vertex") => Stage::Vertex, Ok("fragment") => Stage::Fragment, Ok("kernel") => Stage::Kernel,
        _ => { set_err("stage must be vertex|fragment|kernel"); return -1; }
    };
    let mut values: Vec<(u32, Vec<u8>)> = Vec::with_capacity(n);
    for i in 0..n {
        let idx = unsafe { *indices.add(i) };
        let len = unsafe { *sizes.add(i) } as usize;
        let ptr = unsafe { *payloads.add(i) };
        if ptr.is_null() { set_err("null payload"); return -1; }
        values.push((idx, unsafe { std::slice::from_raw_parts(ptr, len) }.to_vec()));
    }
    let retire = ll.len() > WORKER_RETIRE_INPUT_BYTES;
    let res = on_large_stack_opt(TRANSLATE_STACK_BYTES, retire, || -> Result<Vec<u8>, String> {
        let specialized = with_constants(ll, &values)?;
        // A library may declare `[[visible]]` function references that only a function-constant-disabled
        // path calls. The pre-emit refusal is a TEXT search for `.MTL_VISIBLE_FN_REF`, so it fired on such a
        // module even once the constants had folded the caller away, and every system process that ships one
        // lost the pipeline (loginwindow, Spotlight, icon services, Dock, measured on GA102 and GB206 10-17).
        // Closing the graph against an EMPTY linkage renames each unsupplied stub off `.MTL_VISIBLE_FN_REF`,
        // so a dead reference folds away here and a LIVE one is still refused at emission, by name. That is
        // the contract batch 51 already uses for a partly supplied pipeline; a pipeline that really links
        // functions arrives through nvmtl_translate_linked and does not reach this path.
        let specialized = metal2vulkan::linked_functions::specialize_visible_function_references_cow(
            specialized.as_ref(),
            &metal2vulkan::linked_functions::LinkedFunctionLinkage::default(),
        )
        .map_err(|e| format!("visible function reference: {e}"))?;
        translate_one_here(specialized.as_ref(), st)
    });
    match res.and_then(|r| r) {
        Ok(spv) => {
            let mut b = spv.into_boxed_slice();
            unsafe { *out = b.as_mut_ptr(); *out_len = b.len(); }
            std::mem::forget(b);
            0
        }
        Err(e) => { set_err(&e); -1 }
    }
}) }

/// Fixes the function-constant values of a module made by nvmtl_translate_spec (no translation, one pass over the words).
/// `table` is the table nvmtl_translate_spec returned for that module, `table_len` its length in BYTES; the values are the
/// ones nvmtl_translate_fc takes. A constant left out of the set reads as zero and as not defined.
#[no_mangle]
pub extern "C" fn nvmtl_spec_apply(
    spv: *const u8, spv_len: usize, table: *const u8, table_len: usize,
    indices: *const u32, sizes: *const u32, payloads: *const *const u8, n: usize,
    out: *mut *mut u8, out_len: *mut usize, err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if spv.is_null() || table.is_null() || out.is_null() || out_len.is_null() || table_len % 20 != 0 { return -1; }
    if n > 0 && (indices.is_null() || sizes.is_null() || payloads.is_null()) { return -1; }
    let tb = unsafe { std::slice::from_raw_parts(table, table_len) };
    let w = |c: &[u8], i: usize| u32::from_le_bytes([c[i * 4], c[i * 4 + 1], c[i * 4 + 2], c[i * 4 + 3]]);
    let entries: Vec<metal2vulkan::SpecConstantEntry> = tb.chunks_exact(20).map(|c| metal2vulkan::SpecConstantEntry {
        fc_index: w(c, 0), lane: w(c, 1), spec_id: w(c, 2), size: w(c, 3), byte_offset: w(c, 4) }).collect();
    let mut values: Vec<(u32, Vec<u8>)> = Vec::with_capacity(n);
    for i in 0..n {
        let (idx, len, ptr) = unsafe { (*indices.add(i), *sizes.add(i) as usize, *payloads.add(i)) };
        if ptr.is_null() { set_err("null payload"); return -1; }
        values.push((idx, unsafe { std::slice::from_raw_parts(ptr, len) }.to_vec()));
    }
    match metal2vulkan::apply_function_constant_values(unsafe { std::slice::from_raw_parts(spv, spv_len) }, &entries, &values) {
        Ok(v) => {
            let mut b = v.into_boxed_slice();
            unsafe { *out = b.as_mut_ptr(); *out_len = b.len(); }
            std::mem::forget(b);
            0
        }
        Err(e) => { set_err(&e); -1 }
    }
}) }

/// Translates AIR once, whatever its function constants will be, into SPIR-V whose function constants are
/// specialization constants (see `specialize_function_constants_as_spec_ids`). `table` receives five u32 per constant:
/// function-constant index, lane, SpecId, size in bytes, byte offset inside that constant's payload; `table_len` is its
/// length in BYTES. Free both with nvmtl_translate_free. A module without function constants is an error (-1): it has
/// nothing to specialize and goes through nvmtl_translate.
#[no_mangle]
pub extern "C" fn nvmtl_translate_spec(
    ll: *const c_char, stage: *const c_char,
    out: *mut *mut u8, out_len: *mut usize, table: *mut *mut u8, table_len: *mut usize,
    err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if ll.is_null() || stage.is_null() || out.is_null() || out_len.is_null() || table.is_null() || table_len.is_null() { return -1; }
    let ll = match unsafe { CStr::from_ptr(ll) }.to_str() { Ok(s) => s, Err(_) => { set_err("ll is not utf-8"); return -1; } };
    let _stage_in = match StageInScope::from_air(ll) { Ok(scope) => scope, Err(e) => { set_err(&e); return -1; } };
    let st = match unsafe { CStr::from_ptr(stage) }.to_str() {
        Ok("vertex") => Stage::Vertex, Ok("fragment") => Stage::Fragment, Ok("kernel") => Stage::Kernel,
        _ => { set_err("stage must be vertex|fragment|kernel"); return -1; }
    };
    // the same visible-function closure as nvmtl_translate_fc: an unsupplied stub must not stay a live reference
    let retire = ll.len() > WORKER_RETIRE_INPUT_BYTES;
    let res = on_large_stack_opt(TRANSLATE_STACK_BYTES, retire, || -> Result<(Vec<u8>, Vec<metal2vulkan::SpecConstantEntry>), String> {
        let closed = metal2vulkan::linked_functions::specialize_visible_function_references_cow(
            ll, &metal2vulkan::linked_functions::LinkedFunctionLinkage::default(),
        ).map_err(|e| format!("visible function reference: {e}"))?;
        let spv = translate_one_retrying_dead_code(closed.as_ref(), st, false)?;
        metal2vulkan::specialize_function_constants_as_spec_ids(&spv)
    });
    let (spv, entries) = match res.and_then(|r| r) {
        Ok(v) => v,
        Err(e) => { set_err(&e); return -1; }
    };
    let mut tb: Vec<u8> = Vec::with_capacity(entries.len() * 20);
    for e in &entries {
        for w in [e.fc_index, e.lane, e.spec_id, e.size, e.byte_offset] { tb.extend_from_slice(&w.to_le_bytes()); }
    }
    let mut b = spv.into_boxed_slice();
    let mut t = tb.into_boxed_slice();
    unsafe { *out = b.as_mut_ptr(); *out_len = b.len(); *table = t.as_mut_ptr(); *table_len = t.len(); }
    std::mem::forget(b);
    std::mem::forget(t);
    0
}) }

#[no_mangle]
pub extern "C" fn nvmtl_reflect(
    ll: *const c_char, stage: *const c_char,
    out: *mut *mut u8, out_len: *mut usize,
    err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if ll.is_null() || stage.is_null() || out.is_null() || out_len.is_null() { return -1; }
    let ll = match unsafe { CStr::from_ptr(ll) }.to_str() { Ok(s) => s, Err(_) => { set_err("ll is not utf-8"); return -1; } };
    let st = match unsafe { CStr::from_ptr(stage) }.to_str() {
        Ok("vertex") => Stage::Vertex, Ok("fragment") => Stage::Fragment, Ok("kernel") => Stage::Kernel,
        _ => { set_err("stage must be vertex|fragment|kernel"); return -1; }
    };
    let retire = ll.len() > WORKER_RETIRE_INPUT_BYTES;
    let refl = match on_large_stack_opt(TRANSLATE_STACK_BYTES, retire, || {
        metal2vulkan::reflect_sanitized(ll, st, metal2vulkan::passes::TransformOptions::default())
    }).and_then(|r| r) {
        Ok(r) => r,
        Err(e) => { set_err(&e); return -1; }
    };
    let json = match serde_json::to_vec(&refl) { Ok(v) => v, Err(e) => { set_err(&e.to_string()); return -1; } };
    let mut b = json.into_boxed_slice();
    unsafe { *out = b.as_mut_ptr(); *out_len = b.len(); }
    std::mem::forget(b);
    0
}) }

#[no_mangle]
pub extern "C" fn nvmtl_reflect_fc(
    ll: *const c_char, stage: *const c_char,
    indices: *const u32, sizes: *const u32, payloads: *const *const u8, n: usize,
    out: *mut *mut u8, out_len: *mut usize,
    err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let set_err = |msg: &str| unsafe { write_err_text(err, err_len, msg) };
    if ll.is_null() || stage.is_null() || out.is_null() || out_len.is_null() { return -1; }
    if n > 0 && (indices.is_null() || sizes.is_null() || payloads.is_null()) { return -1; }
    let ll = match unsafe { CStr::from_ptr(ll) }.to_str() { Ok(s) => s, Err(_) => { set_err("ll is not utf-8"); return -1; } };
    let st = match unsafe { CStr::from_ptr(stage) }.to_str() {
        Ok("vertex") => Stage::Vertex, Ok("fragment") => Stage::Fragment, Ok("kernel") => Stage::Kernel,
        _ => { set_err("stage must be vertex|fragment|kernel"); return -1; }
    };
    let mut values: Vec<(u32, Vec<u8>)> = Vec::with_capacity(n);
    for i in 0..n {
        let idx = unsafe { *indices.add(i) };
        let len = unsafe { *sizes.add(i) } as usize;
        let ptr = unsafe { *payloads.add(i) };
        if ptr.is_null() { set_err("null payload"); return -1; }
        values.push((idx, unsafe { std::slice::from_raw_parts(ptr, len) }.to_vec()));
    }
    let retire = ll.len() > WORKER_RETIRE_INPUT_BYTES;
    let refl = match on_large_stack_opt(TRANSLATE_STACK_BYTES, retire, || {
        let specialized = with_constants(ll, &values)?;
        metal2vulkan::reflect_sanitized(specialized.as_ref(), st, metal2vulkan::passes::TransformOptions::default())
    }).and_then(|r| r) {
        Ok(r) => r,
        Err(e) => { set_err(&e); return -1; }
    };
    let json = match serde_json::to_vec(&refl) { Ok(v) => v, Err(e) => { set_err(&e.to_string()); return -1; } };
    let mut b = json.into_boxed_slice();
    unsafe { *out = b.as_mut_ptr(); *out_len = b.len(); }
    std::mem::forget(b);
    0
}) }

#[inline]
pub(crate) fn words_to_le_bytes(words: &[u32]) -> Vec<u8> {
    let mut out = Vec::with_capacity(words.len() * 4);
    for &w in words {
        out.extend_from_slice(&w.to_le_bytes());
    }
    out
}

mod buffer_addresses;
mod small_blocks;
mod storage_offset;
mod exact_words;
mod wide_loads;
#[cfg(test)]
mod chosen_pointer_tests;
mod align_guard;
mod any_offset;
mod table_ubo;
mod g2_inline;
mod linearize;
mod uniform_cbuf;

// Pipeline-local GL optimization. The caller identifies the Metal slot from AIR;
// failure leaves its already compiled physical-address pipeline available.
#[no_mangle]
pub unsafe extern "C" fn nvmtl_promote_gl_uniform(
    data: *const u8, len: usize, binding: u32, limit: u32,
    out: *mut *mut u8, out_len: *mut usize, extent: *mut u32,
    err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    if data.is_null() || out.is_null() || out_len.is_null() || extent.is_null() { return -1; }
    *out = std::ptr::null_mut(); *out_len = 0; *extent = 0;
    match uniform_cbuf::promote(std::slice::from_raw_parts(data, len), binding, limit) {
        Ok((v, size)) => {
            let mut b = v.into_boxed_slice();
            *out = b.as_mut_ptr(); *out_len = b.len(); *extent = size;
            std::mem::forget(b); 0
        }
        Err(e) => {
            write_err_text(err, err_len, &e);
            -1
        }
    }
}) }

#[cfg(test)]
mod gl_translation_tests {
    use super::*;
    use spirv_tools::val::Validator;

    #[test]
    fn minecraft_uniform_and_sampler_shaders_validate_through_address_lowering() {
        for ll in [
            include_str!("../../translator/tests/fixtures/gl/ivec3_uniform_through_float_gep.ll"),
            include_str!("../../translator/tests/fixtures/gl/sampler2d_param_chosen_by_constant.ll"),
        ] {
            let spv = translate_one(ll, Stage::Vertex).expect("GL vertex shader translates");
            let lowered = buffer_addresses::lower(&spv).expect("buffer-address lowering");
            let uniform = table_ubo::convert(&lowered).expect("dynamic uniform address table");
            for bytes in [&spv, &lowered, &uniform] {
                let words: Vec<u32> = bytes.chunks_exact(4).map(|w| u32::from_le_bytes(w.try_into().unwrap())).collect();
                let mut options = spirv_tools::val::ValidatorOptions::default();
                options.scalar_block_layout = true;
                spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2))
                    .validate(&words, Some(options)).expect("GL shader remains valid Vulkan 1.2 SPIR-V");
            }
        }
    }
}

#[cfg(test)]
mod storage_caps_tests {
    use super::*;
    use spirv_tools::val::Validator;
    #[test] #[ignore] fn corpus_formatless_storage_images() {
        use std::collections::BTreeMap;
        let check=|b:&[u8]|->Result<(),String>{ let w:Vec<u32>=b.chunks_exact(4).map(|w|u32::from_le_bytes(w.try_into().unwrap())).collect();
            spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&w,None).map_err(|e|e.to_string()) };
        let mut files:Vec<_>=std::fs::read_dir("/Library/GPUBundles/nvmtl/aircache").unwrap().filter_map(|e|e.ok()).map(|e|e.path()).collect(); files.sort();
        let t0=std::time::Instant::now();
        let mut nostex=0; let (mut units,mut same,mut differ_ok,mut differ_bad,mut differ_wasbad,mut refused,mut rescued,mut both_err)=(0,0,0,0,0,0,0,0);
        let mut why:BTreeMap<String,(u32,String)>=BTreeMap::new();
        for f in files.iter().step_by(4) {
            if t0.elapsed().as_secs()>480 { println!("STOPPED EARLY at the 480 s cap"); break; }
            let ll=match std::fs::read_to_string(f){Ok(s)=>s,Err(_)=>continue};
            for (tag,st) in [("!air.vertex =",Stage::Vertex),("!air.fragment =",Stage::Fragment),("!air.kernel =",Stage::Kernel)] {
                if !ll.contains(tag) { continue; }
                units+=1;
                let old=metal2vulkan::translate_native_no_retry(&ll,st);
                let Some(o)=formatless_options(&ll,st,3) else { nostex+=1; continue; };
                let new=metal2vulkan::translate_native_no_retry_with_options(&ll,st,o);
                match (old,new) {
                    (Err(_),Err(_))=>both_err+=1,
                    (Err(_),Ok(_))=>rescued+=1,
                    (Ok(_),Err(e))=>{ refused+=1; let k:String=e.chars().filter(|c|!c.is_ascii_digit()).take(120).collect();
                        let v=why.entry(k).or_insert((0,f.file_name().unwrap().to_string_lossy().into())); v.0+=1; }
                    (Ok(a),Ok(b))=>{ if a==b { same+=1; } else { match (check(&a).is_ok(),check(&b)) {
                        (_,Ok(()))=>differ_ok+=1, (false,Err(_))=>differ_wasbad+=1,
                        (true,Err(e))=>{ differ_bad+=1; let k:String=format!("INVALID: {}",e.chars().filter(|c|!c.is_ascii_digit()).take(110).collect::<String>());
                            let v=why.entry(k).or_insert((0,f.file_name().unwrap().to_string_lossy().into())); v.0+=1; } } } }
                }
            }
        }
        println!("FORMATLESS stride 4: units {units}  no-float-storage-image(untouched) {nostex}  byte-identical {same}  differ+valid {differ_ok}  differ+NOW-INVALID {differ_bad}  differ+was-already-invalid {differ_wasbad}  refused->fallback {refused}  rescued {rescued}  both-err {both_err}  in {} s",t0.elapsed().as_secs());
        for (k,(n,f)) in &why { println!("  {n:5}  {k}   e.g. {f}"); }
        assert_eq!(differ_bad,0,"the formatless state turned a VALID module INVALID");
    }
}
#[no_mangle]
pub unsafe extern "C" fn nvmtl_lower_buffer_addresses(
    data: *const u8, len: usize, out: *mut *mut u8, out_len: *mut usize,
    err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    if data.is_null() || out.is_null() || out_len.is_null() { return -1; }
    match buffer_addresses::lower(std::slice::from_raw_parts(data,len)) {
        Ok(v) => { let mut b=v.into_boxed_slice(); *out=b.as_mut_ptr(); *out_len=b.len(); std::mem::forget(b); 0 }
        Err(e) => { write_err_text(err, err_len, &e); -1 }
    }
}) }
#[no_mangle]
pub unsafe extern "C" fn nvmtl_table_to_uniform(
    data: *const u8, len: usize, out: *mut *mut u8, out_len: *mut usize,
    err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    if data.is_null() || out.is_null() || out_len.is_null() { return -1; }
    match table_ubo::convert(std::slice::from_raw_parts(data,len)) {
        Ok(v) => { let mut b=v.into_boxed_slice(); *out=b.as_mut_ptr(); *out_len=b.len(); std::mem::forget(b); 0 }
        Err(e) => { write_err_text(err, err_len, &e); -1 }
    }
}) }
/// Backward-compatible `flags` bit 4 on `nvmtl_lower_buffer_addresses_ex` / `_g2`:
/// inspect alignment promises and clamp them in-place during the same single-pass lowering
/// (eliminating the caller's second invocation). Zeroes `info[0]` (mask) and `info[2]`
/// (untraceable) on return so callers skip any legacy 2nd `flags=1` fallback pass while still
/// exposing pre-clamp `info[1]` (max req) and `info[3]` (access count).
pub const FLAG_AUTO_CLAMP_ALIGN: u32 = 0x10;
/// `flags` bits 5 and 6: the module for buffers bound on any multiple of 2 bytes, or of 1 byte (see `any_offset`).
pub const FLAG_ANY_2: u32 = 0x20;
pub const FLAG_ANY_1: u32 = 0x40;
/// `flags` bit 7: `info` has six entries; `info[4]` and `info[5]` receive `buffer_addresses::Starts` (`by2`, `by4`),
/// also when the call fails.
pub const FLAG_REPORT_STARTS: u32 = 0x80;

fn lower_buffer_addresses_fused(
    bytes: &[u8],
    flags: u32,
    g2_mask: Option<u32>,
    starts: &mut buffer_addresses::Starts,
) -> Result<(Vec<u8>, align_guard::Report, u32), String> {
    use rspirv::binary::Assemble;
    let mut m = rspirv::dr::load_bytes(bytes).map_err(|e| e.to_string())?;
    let unit = if flags & FLAG_ANY_1 != 0 { 1 } else if flags & FLAG_ANY_2 != 0 { 2 } else { 0 };
    let mut dirty = buffer_addresses::lower_module(&mut m, unit, starts)?;
    if flags & 2 != 0 {
        dirty |= table_ubo::convert_module(&mut m)?;
    }
    let eligible = if let Some(mask) = g2_mask {
        let (changed, elig) = g2_inline::apply_module(&mut m, if flags & 4 != 0 { mask } else { 0 })?;
        dirty |= changed;
        elig
    } else {
        0
    };
    let clamp = (flags & 1 != 0) || (flags & FLAG_AUTO_CLAMP_ALIGN != 0);
    let (clamped, rep) = align_guard::guard_module(&mut m, clamp)?;
    dirty |= clamped;
    let out = if dirty {
        words_to_le_bytes(&m.assemble())
    } else {
        bytes.to_vec()
    };
    Ok((out, rep, eligible))
}

#[no_mangle]
pub unsafe extern "C" fn nvmtl_lower_buffer_addresses_ex(
    data: *const u8, len: usize, flags: u32, out: *mut *mut u8, out_len: *mut usize, info: *mut u32,
    err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    if data.is_null() || out.is_null() || out_len.is_null() { return -1; }
    let mut starts = Default::default();
    let lowered = lower_buffer_addresses_fused(std::slice::from_raw_parts(data, len), flags, None, &mut starts);
    if !info.is_null() && flags & FLAG_REPORT_STARTS != 0 {   // for a refused module too: it runs with descriptors
        *info.add(4) = starts.by2;
        *info.add(5) = starts.by4;
    }
    match lowered {
        Ok((v, rep, _)) => {
            if !info.is_null() {
                let fully_clamped = (flags & FLAG_AUTO_CLAMP_ALIGN) != 0 && rep.clamped == rep.accesses;
                *info = if fully_clamped { 0 } else { rep.mask };
                *info.add(1) = rep.req;
                *info.add(2) = if fully_clamped { 0 } else { rep.untraceable as u32 };
                *info.add(3) = rep.accesses;
            }
            let mut b=v.into_boxed_slice(); *out=b.as_mut_ptr(); *out_len=b.len(); std::mem::forget(b); 0
        }
        Err(e) => { write_err_text(err, err_len, &e); -1 }
    }
}) }
#[no_mangle]
pub unsafe extern "C" fn nvmtl_lower_buffer_addresses_g2(
    data: *const u8, len: usize, flags: u32, mask: u32, out: *mut *mut u8, out_len: *mut usize, info: *mut u32,
    err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    if data.is_null() || out.is_null() || out_len.is_null() { return -1; }
    match lower_buffer_addresses_fused(std::slice::from_raw_parts(data, len), flags, Some(mask), &mut Default::default()) {
        Ok((v, rep, eligible)) => {
            if !info.is_null() {
                let fully_clamped = (flags & FLAG_AUTO_CLAMP_ALIGN) != 0 && rep.clamped == rep.accesses;
                *info = if fully_clamped { 0 } else { rep.mask };
                *info.add(1) = rep.req;
                *info.add(2) = if fully_clamped { 0 } else { rep.untraceable as u32 };
                *info.add(3) = rep.accesses;
                *info.add(4) = eligible;
            }
            let mut b=v.into_boxed_slice(); *out=b.as_mut_ptr(); *out_len=b.len(); std::mem::forget(b); 0
        }
        Err(e) => { write_err_text(err, err_len, &e); -1 }
    }
}) }
#[no_mangle]
pub unsafe extern "C" fn nvmtl_translate_samplers(
    ll: *const c_char, stage: *const c_char, json: *const c_char,
    out: *mut *mut u8, out_len: *mut usize, err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let result = (|| -> Result<Vec<u8>, String> {
        if ll.is_null() || stage.is_null() || json.is_null() || out.is_null() || out_len.is_null() {
            return Err("null sampler argument".into());
        }
        let ll = CStr::from_ptr(ll).to_str().map_err(|e| e.to_string())?;
        let _stage_in = StageInScope::from_air(ll)?;
        let st = match CStr::from_ptr(stage).to_bytes() {
            b"vertex" => Stage::Vertex,
            b"fragment" => Stage::Fragment,
            b"kernel" => Stage::Kernel,
            _ => return Err("bad stage".into()),
        };
        let json_str = CStr::from_ptr(json).to_str().map_err(|e| e.to_string())?;
        let retire = ll.len() > WORKER_RETIRE_INPUT_BYTES;
        on_large_stack_opt(TRANSLATE_STACK_BYTES, retire, || {
            metal2vulkan::with_parse_cache(|| {
                let mut j: serde_json::Value = serde_json::from_str(json_str).map_err(|e| e.to_string())?;
                let constants: std::collections::BTreeMap<u32, Vec<u8>> =
                    serde_json::from_value(j["constants"].clone()).map_err(|e| e.to_string())?;
                let values: Vec<_> = constants.into_iter().collect();
                let specialized = metal2vulkan::specialize_air_function_constants(ll, &values)?;
                let specialized = metal2vulkan::linked_functions::specialize_visible_function_references_cow(
                    specialized.as_ref(),
                    &metal2vulkan::linked_functions::LinkedFunctionLinkage::default(),
                )?;
                let ll = specialized.as_ref();
                let reflection = metal2vulkan::reflect_sanitized(
                    ll,
                    st,
                    metal2vulkan::passes::TransformOptions::default(),
                )?;
                // Non-numeric variant keys also make older translators refuse an A8 request.
                let a8_slots: Vec<u32> = match j["samplers"].as_object_mut().and_then(|m| m.remove("a8_storage")) {
                    Some(slots) => serde_json::from_value(slots).map_err(|e| e.to_string())?,
                    None => Vec::new(),
                };
                let states: std::collections::BTreeMap<u32, metal2vulkan::reflect::RuntimeSamplerState> =
                    serde_json::from_value(j["samplers"].clone()).map_err(|e| e.to_string())?;
                let formatless_opt = formatless_options_from_reflection(&reflection, CAPS.load(Ordering::Relaxed));
                let mut opts = formatless_opt.unwrap_or_default();
                let a8 = j["a8_targets"].as_u64().unwrap_or(0) as u32;   // Metal A8Unorm colour attachments, bit per location
                opts = opts.with_a8_render_targets(a8);
                // Vertex amplification: the pipeline's render pass runs this many views (VK_KHR_multiview); the shader's view
                // index reads the Vulkan view index. 0 or 1 keeps the single-view translation (a view index reads constant 0).
                let amp = j["vertex_amplification"].as_u64().unwrap_or(0).min(32) as u32;
                if amp > 1 { opts.vertex_amplification_count = amp; }
                let mut used = 0;
                for idx in a8_slots {
                    use metal2vulkan::reflect::{ResourceKind, ResourceAccess, RuntimeStorageImageState, RuntimeStorageImageFormat, RuntimeStorageImageCapabilities};
                    if reflection.bindings.iter().any(|b| b.kind == ResourceKind::TextureArray && b.access == Some(ResourceAccess::Storage)
                        && idx >= b.metal_index && idx - b.metal_index < b.descriptor.map_or(128, |d| d.count)) {
                        return Err(format!("A8 storage texture arrays are unsupported at slot {idx}"));
                    }
                    if !reflection.bindings.iter().any(|b| b.kind == ResourceKind::StorageImage && b.metal_index == idx) { continue; }
                    opts = opts.with_runtime_storage_image(idx, RuntimeStorageImageState {
                        format: RuntimeStorageImageFormat::A8Unorm,
                        capabilities: RuntimeStorageImageCapabilities { storage_image: true, ..Default::default() },
                    })?;
                    used += 1;
                }
                for (idx, state) in states {
                    if reflection.bindings.iter().any(|b| b.kind == metal2vulkan::reflect::ResourceKind::Sampler && b.metal_index == idx) {
                        opts = opts.with_runtime_sampler(idx, state)?;
                        used += 1;
                    }
                }
                if used == 0 && a8 == 0 && amp <= 1 {
                    let orig_ptr = ll.as_ptr();
                    let orig_len = ll.len();
                    return translate_with_last_resorts(ll, true, |cur_ll| {
                        let pre = if cur_ll.as_ptr() == orig_ptr && cur_ll.len() == orig_len {
                            Some(formatless_opt)
                        } else {
                            None
                        };
                        translate_one_as_written_with_formatless(cur_ll, st, pre)
                    });
                }
                let opts = apply_tg(opts);
                // the shader without this state may need them, and the plugin asks for the variant when it draws
                translate_with_last_resorts(ll, true, |ll| {
                    metal2vulkan::translate_native_no_retry_constructed_with_options(ll, st, opts)
                })
            })
        })?
    })();
    match result {
        Ok(bytes) => {
            let mut b = bytes.into_boxed_slice();
            *out = b.as_mut_ptr();
            *out_len = b.len();
            std::mem::forget(b);
            0
        }
        Err(e) => {
            write_err_text(err, err_len, &e);
            -1
        }
    }
}) }
// The k7-diagnostic fixtures (GPUPass.ll, named-*.spv) are not in the repository. The tests that read them are #[ignore]d and
// take the directory from NVMTL_K7_FIXTURES (run them with `cargo test -- --ignored`). A path written as a shell variable inside
// a Rust string is never expanded, so every run of those tests ended in NotFound.
#[cfg(test)]
fn k7_fixture(file: &str) -> std::path::PathBuf {
    let dir = std::env::var("NVMTL_K7_FIXTURES").unwrap_or_else(|_| panic!("NVMTL_K7_FIXTURES is not set: it names the directory holding {file}"));
    std::path::PathBuf::from(dir).join(file)
}
#[cfg(test)]
mod pixel_sampler_checks {
 use super::*;
 use spirv_tools::val::Validator;
 #[test]
 #[ignore = "needs the k7-diagnostic fixtures; set NVMTL_K7_FIXTURES"]
 fn compositor_pixel_sampler_spirv_validates() {
  let ll=std::fs::read_to_string(k7_fixture("GPUPass.ll")).unwrap();
  let ll=std::ffi::CString::new(ll).unwrap();let stage=std::ffi::CString::new("fragment").unwrap();
  for filter in ["Nearest","Linear"] { for gamma in [0u8,4] {
   let state=serde_json::json!({"min_filter":filter,"mag_filter":filter,"mip_filter":"None","address_mode_s":"ClampToEdge","address_mode_t":"ClampToEdge","address_mode_r":"ClampToEdge","coordinates":"Pixel","compare_function":"None","max_anisotropy":1,"lod_min_clamp":0.0,"lod_max_clamp":1000.0,"border_color":"TransparentBlack","reduction":"WeightedAverage","lod_bias":0.0});
   let j=serde_json::json!({"samplers":{"0":state,"14":state},"constants":{"0":[gamma,0,0,0],"1":[0,0,0,0]}});
   let j=std::ffi::CString::new(j.to_string()).unwrap();let(mut out,mut len)=(std::ptr::null_mut(),0);let mut err=[0i8;2048];
   let rc=unsafe {nvmtl_translate_samplers(ll.as_ptr(),stage.as_ptr(),j.as_ptr(),&mut out,&mut len,err.as_mut_ptr(),err.len())};
   assert_eq!(rc,0,"{}",unsafe{CStr::from_ptr(err.as_ptr())}.to_string_lossy());
   let bytes=unsafe{std::slice::from_raw_parts(out,len)};
   let words:Vec<u32>=bytes.chunks_exact(4).map(|c|u32::from_le_bytes(c.try_into().unwrap())).collect();
   spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&words,None).unwrap();
   nvmtl_translate_free(out,len);
   println!("PASS compositor {filter} gamma={gamma}: Vulkan 1.2 SPIR-V valid; unused bound sampler filtered");
  }}
 }
}
#[cfg(test)]
mod ca_named_checks {
 use crate::k7_fixture;
 use spirv_tools::val::Validator;
 #[test]
 #[ignore = "needs the k7-diagnostic fixtures; set NVMTL_K7_FIXTURES"]
 fn ca_named_modules_validate() {
  for name in ["fixed_vert_lpf_spc","fixed_frag_lpf_cpf"] {
   let b=std::fs::read(k7_fixture(&format!("named-{name}.spv"))).unwrap();
   let w:Vec<u32>=b.chunks_exact(4).map(|c|u32::from_le_bytes(c.try_into().unwrap())).collect();
   spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&w,None).unwrap();
   println!("PASS CoreAnimation {name}: named scalar/vector specialization validates");
  }
 }
}

#[cfg(test)]
mod threadgroup_configuration_tests {
    use super::*;
    use std::sync::{Arc, Barrier};

    #[test]
    fn simultaneous_translations_keep_independent_lengths() {
        nvmtl_translate_set_threadgroup_lengths(std::ptr::null(), 0);
        let rendezvous = Arc::new(Barrier::new(3));
        let handles = [64u32, 8720].map(|bytes| {
            let rendezvous = Arc::clone(&rendezvous);
            std::thread::spawn(move || {
                nvmtl_translate_set_threadgroup_lengths(&bytes, 1);
                rendezvous.wait();
                let actual = threadgroup_lengths();
                rendezvous.wait();
                assert_eq!(actual, vec![(0, bytes)]);
                nvmtl_translate_set_threadgroup_lengths(std::ptr::null(), 0);
                assert!(threadgroup_lengths().is_empty());
            })
        });
        rendezvous.wait();
        let main_lengths = threadgroup_lengths();
        rendezvous.wait();
        for handle in handles { handle.join().expect("worker configuration"); }
        assert!(main_lengths.is_empty());
    }

    // A kernel that binds a sampler takes the sampler path, which used to drop the threadgroup lengths: the Workgroup
    // array kept its 512-element default, so a kernel asking for 16384 bytes of float4 (VideoToolbox's scaler) got half.
    const SAMPLER_AND_THREADGROUP_KERNEL: &str = r#"
target triple = "spirv-unknown-vulkan1.2"

define void @k(ptr addrspace(1) %texture, ptr addrspace(2) %sampler, ptr addrspace(3) %temp, ptr addrspace(1) %out, i32 %i) {
entry:
  %sample = call { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1) %texture, ptr addrspace(2) %sampler, <2 x float> zeroinitializer, i1 false, <2 x i32> zeroinitializer, i1 false, float 0.000000e+00, float 0.000000e+00, i32 0)
  %color = extractvalue { <4 x float>, i8 } %sample, 0
  %idx = zext i32 %i to i64
  %slot = getelementptr inbounds <4 x float>, ptr addrspace(3) %temp, i64 %idx
  store <4 x float> %color, ptr addrspace(3) %slot, align 16
  %back = load <4 x float>, ptr addrspace(3) %slot, align 16
  store <4 x float> %back, ptr addrspace(1) %out, align 16
  ret void
}

declare { <4 x float>, i8 } @air.sample_texture_2d.v4f32(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i1, float, float, i32)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6, !7}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<float, sample>", !"air.arg_name", !"texture"}
!4 = !{i32 1, !"air.sampler", !"air.location_index", i32 0, i32 1, !"air.arg_type_name", !"sampler", !"air.arg_name", !"sampler"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 3, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"float4", !"air.arg_name", !"temp"}
!6 = !{i32 3, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"float4", !"air.arg_name", !"out"}
!7 = !{i32 4, !"air.thread_position_in_threadgroup", !"air.arg_type_name", !"uint", !"air.arg_name", !"i"}
"#;

    fn workgroup_array_elements_after_sampler_translation(tg_bytes: Option<u32>) -> u32 {
        match tg_bytes {
            Some(bytes) => nvmtl_translate_set_threadgroup_lengths(&bytes, 1),
            None => nvmtl_translate_set_threadgroup_lengths(std::ptr::null(), 0),
        }
        let ll = std::ffi::CString::new(SAMPLER_AND_THREADGROUP_KERNEL).unwrap();
        let stage = std::ffi::CString::new("kernel").unwrap();
        let state = serde_json::json!({"min_filter":"Nearest","mag_filter":"Nearest","mip_filter":"None","address_mode_s":"ClampToEdge","address_mode_t":"ClampToEdge","address_mode_r":"ClampToEdge","coordinates":"Normalized","compare_function":"None","max_anisotropy":1,"lod_min_clamp":0.0,"lod_max_clamp":1000.0,"border_color":"TransparentBlack","reduction":"WeightedAverage","lod_bias":0.0});
        let json = std::ffi::CString::new(serde_json::json!({"samplers":{"0":state},"constants":{}}).to_string()).unwrap();
        let (mut out, mut len) = (std::ptr::null_mut(), 0usize);
        let mut err = [0 as c_char; 2048];
        let rc = unsafe { nvmtl_translate_samplers(ll.as_ptr(), stage.as_ptr(), json.as_ptr(), &mut out, &mut len, err.as_mut_ptr(), err.len()) };
        nvmtl_translate_set_threadgroup_lengths(std::ptr::null(), 0);
        assert_eq!(rc, 0, "{}", unsafe { CStr::from_ptr(err.as_ptr()) }.to_string_lossy());
        let spv = unsafe { std::slice::from_raw_parts(out, len) }.to_vec();
        nvmtl_translate_free(out, len);
        let module = rspirv::dr::load_bytes(&spv).expect("load spv");
        let constants: std::collections::HashMap<u32, u32> = module.types_global_values.iter()
            .filter(|i| i.class.opcode == rspirv::spirv::Op::Constant)
            .filter_map(|i| match (i.result_id, i.operands.first()) {
                (Some(id), Some(rspirv::dr::Operand::LiteralBit32(v))) => Some((id, *v)),
                _ => None,
            }).collect();
        // the Workgroup variable's pointee array, found through the variable rather than by "the only array"
        let workgroup_pointee = module.types_global_values.iter().find_map(|i| {
            (i.class.opcode == rspirv::spirv::Op::Variable
                && i.operands.first() == Some(&rspirv::dr::Operand::StorageClass(rspirv::spirv::StorageClass::Workgroup)))
                .then(|| i.result_type)
        }).flatten().expect("a Workgroup variable");
        let array = module.types_global_values.iter().find(|i| i.result_id == Some(workgroup_pointee))
            .and_then(|ptr| match ptr.operands.get(1) { Some(rspirv::dr::Operand::IdRef(t)) => Some(*t), _ => None })
            .expect("the pointer's pointee");
        let length_id = module.types_global_values.iter().find(|i| i.result_id == Some(array))
            .and_then(|a| match a.operands.get(1) { Some(rspirv::dr::Operand::IdRef(c)) => Some(*c), _ => None })
            .expect("an array type");
        constants[&length_id]
    }

    #[test]
    fn sampler_specialization_keeps_the_threadgroup_length() {
        assert_eq!(workgroup_array_elements_after_sampler_translation(None), 512, "no length: the default");
        assert_eq!(workgroup_array_elements_after_sampler_translation(Some(16384)), 1024, "16384 bytes of float4");
        assert_eq!(workgroup_array_elements_after_sampler_translation(Some(4096)), 256, "4096 bytes of float4");
    }
}

#[cfg(test)]
mod stage_in_tests {
    use super::*;

    #[test]
    fn a_well_formed_stage_input_layout_is_accepted_and_applied_to_the_next_translation() {
        // one Float3 attribute at offset 0 of buffer 1, which steps by thread x with a 12-byte stride
        let words = [1u32, 0, 1, 0, 30, 1, 1, 12, 5, 1];
        assert_eq!(nvmtl_translate_set_kernel_stage_in(words.as_ptr(), words.len() as u32), 1);
        let o = apply_tg(Default::default());
        let (attribute, layout) = o.kernel_stage_in.attribute(0).expect("attribute 0 is described");
        assert_eq!((attribute.buffer_index, attribute.offset), (1, 0));
        assert_eq!(layout.stride, 12);
        assert!(o.no_bindless_storage, "a plugin that does not set bit 5 has no storage images in its heap");
        assert_eq!(nvmtl_translate_set_kernel_stage_in(std::ptr::null(), 0), 1);
        {
            let _scope = StageInScope::from_air("define\n; nvmtl.stage_in 1 0 1 0 36 1 1 4 5 1\n").expect("layout").expect("present");
            assert_eq!(apply_tg(Default::default()).kernel_stage_in.attribute(0).expect("attribute 0").0.buffer_index, 1);
        }
        assert!(apply_tg(Default::default()).kernel_stage_in.is_empty(), "the layout ends with its call");
        assert!(StageInScope::from_air("define\n; nvmtl.stage_in 0 1 1 4 7 1\n").is_err(), "an indexed step function");
        assert!(apply_tg(Default::default()).kernel_stage_in.is_empty(), "count 0 clears it");
    }

    #[test]
    fn a_truncated_or_unsupported_stage_input_layout_is_refused_and_leaves_nothing_set() {
        let truncated = [1u32, 0, 1, 0];
        assert_eq!(nvmtl_translate_set_kernel_stage_in(truncated.as_ptr(), 4), 0);
        for format in (1..=55).filter(|f| !matches!(f, 43 | 44)) {
            assert!(metal2vulkan::passes::StageInFormat::from_metal(format).is_some(), "MTLAttributeFormat {format}");
        }
        let unsupported_format = [1u32, 0, 1, 0, 43, 0];
        assert_eq!(nvmtl_translate_set_kernel_stage_in(unsupported_format.as_ptr(), 6), 0);
        let without_its_index_buffer = [1u32, 0, 1, 0, 30, 1, 1, 12, 7, 1];
        assert_eq!(nvmtl_translate_set_kernel_stage_in(without_its_index_buffer.as_ptr(), 10), 0);
        let indexed_with_a_rate = [1u32, 0, 1, 0, 30, 1, 1, 12, 7, 2, 19, 1];
        assert_eq!(nvmtl_translate_set_kernel_stage_in(indexed_with_a_rate.as_ptr(), 12), 0);
        assert!(apply_tg(Default::default()).kernel_stage_in.is_empty());
    }
}

#[cfg(test)]
mod vertex_amplification_tests {
    use super::*;
    use spirv_tools::val::Validator;

    const VERT: &str = r#"
source_filename = "synth_vertex_amplification_id"
target datalayout = "e-p:64:64:64"
target triple = "air64-apple-macosx14.0.0"

define <4 x float> @vert(i16 %amp) local_unnamed_addr #0 {
  %wide = zext i16 %amp to i32
  %f = uitofp i32 %wide to float
  %v = insertelement <4 x float> zeroinitializer, float %f, i64 0
  ret <4 x float> %v
}

attributes #0 = { nounwind }

!air.vertex = !{!0}
!0 = !{ptr @vert, !1, !3}
!1 = !{!2}
!2 = !{i32 0, !"air.position", !"air.arg_type_name", !"float4", !"air.arg_name", !"pos"}
!3 = !{!4}
!4 = !{i32 0, !"air.amplification_id", !"air.arg_type_name", !"ushort", !"air.arg_name", !"amp"}
"#;

    fn words(b: &[u8]) -> Vec<u32> { b.chunks_exact(4).map(|c| u32::from_le_bytes(c.try_into().unwrap())).collect() }
    // true when the module declares OpCapability MultiView (4439) and decorates a variable BuiltIn ViewIndex (4440)
    fn multiview(w: &[u32]) -> (bool, bool) {
        let (mut cap, mut view) = (false, false);
        let mut i = 5;
        while i < w.len() {
            let (op, len) = (w[i] & 0xffff, (w[i] >> 16) as usize);
            if len == 0 || i + len > w.len() { break; }
            if op == 17 && len == 2 && w[i + 1] == 4439 { cap = true; }
            if op == 71 && len >= 4 && w[i + 2] == 11 && w[i + 3] == 4440 { view = true; }
            i += len;
        }
        (cap, view)
    }
    fn run(json: serde_json::Value) -> Vec<u32> {
        let ll = std::ffi::CString::new(VERT).unwrap();
        let stage = std::ffi::CString::new("vertex").unwrap();
        let j = std::ffi::CString::new(json.to_string()).unwrap();
        let (mut out, mut len) = (std::ptr::null_mut(), 0usize);
        let mut err = [0i8; 2048];
        let rc = unsafe { nvmtl_translate_samplers(ll.as_ptr(), stage.as_ptr(), j.as_ptr(), &mut out, &mut len, err.as_mut_ptr(), err.len()) };
        assert_eq!(rc, 0, "{}", unsafe { CStr::from_ptr(err.as_ptr()) }.to_string_lossy());
        let w = words(unsafe { std::slice::from_raw_parts(out, len) });
        nvmtl_translate_free(out, len);
        w
    }

    #[test]
    fn a_pipeline_that_amplifies_gets_a_multiview_shader_and_one_that_does_not_keeps_constant_zero() {
        let plain = run(serde_json::json!({"samplers": {}, "constants": {}}));
        assert_eq!(multiview(&plain), (false, false), "an ordinary pipeline's shader must not use the view index");
        let one = run(serde_json::json!({"samplers": {}, "constants": {}, "vertex_amplification": 1}));
        assert_eq!(multiview(&one), (false, false), "count 1 is the ordinary shader");
        let two = run(serde_json::json!({"samplers": {}, "constants": {}, "vertex_amplification": 2}));
        assert_eq!(multiview(&two), (true, true), "count 2 must declare MultiView and read the ViewIndex builtin");
        spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(&two, None).expect("the amplified module validates");
    }
}

// A tile function (implicit imageblock access) as AIR text for a compute kernel over the colour attachments, one threadgroup per
// tile of tile_w x tile_h pixels. The returned text is what the ordinary translation entry points take; free it with
// nvmtl_translate_free (len bytes). The attachments appear as read_write textures at metal index 120 + attachment.
#[no_mangle]
pub unsafe extern "C" fn nvmtl_tile_rewrite(
    ll: *const c_char, tile_w: u32, tile_h: u32, samples: u32,
    out: *mut *mut u8, out_len: *mut usize, err: *mut c_char, err_len: usize,
) -> i32 { guarded!(-1, err, err_len, {
    let result = (|| -> Result<String, String> {
        if ll.is_null() || out.is_null() || out_len.is_null() { return Err("null tile argument".into()) }
        if tile_w == 0 || tile_h == 0 || tile_w > 1024 || tile_h > 1024 { return Err(format!("tile {tile_w}x{tile_h} is outside 1..1024")) }
        let ll = CStr::from_ptr(ll).to_str().map_err(|e| e.to_string())?;
        if !matches!(samples, 1 | 2 | 4 | 8) { return Err(format!("{samples} samples is not a Metal sample count")) }
        metal2vulkan::rewrite_tile_kernel(ll, [tile_w, tile_h], samples)
    })();
    match result {
        Ok(text) => { let mut b = text.into_bytes().into_boxed_slice(); *out = b.as_mut_ptr(); *out_len = b.len(); std::mem::forget(b); 0 }
        Err(e) => { write_err_text(err, err_len, &e); -1 }
    }
}) }

#[cfg(test)]
mod tile_function_constant_tests {
    use super::*;
    use spirv_tools::val::Validator;

    // a tile function with a function constant, in the sanitized shape (AIR from Apple's compiler, pointers opaque)
    const TILE_FC: &str = r#"
%"struct.metal::_imageblock_base" = type { ptr addrspace(4) }
@_ZL5boost = internal unnamed_addr addrspace(2) global i8 undef, align 1
@_Z5boost.MTL_FC_INIT_0_b = linkonce_odr hidden local_unnamed_addr addrspace(2) externally_initialized constant i8 undef, section "air.fc_initializer", align 1
define void @tile_fc(%"struct.metal::_imageblock_base" %0, <2 x i16> noundef %1) local_unnamed_addr #0 {
  %3 = tail call fast <4 x half> @air.load.implicit_imageblock.v4f16(i32 0, <2 x i16> %1, i32 0, i16 0) #4
  %4 = load i8, ptr addrspace(2) @_ZL5boost, align 1, !range !27
  %5 = icmp eq i8 %4, 0
  %6 = extractelement <4 x half> %3, i64 0
  %7 = fadd fast half %6, 0xH3800
  %8 = insertelement <4 x half> %3, half %7, i64 0
  %9 = select i1 %5, <4 x half> %3, <4 x half> %8
  tail call void @air.store.implicit_imageblock.v4f16(<4 x half> %9, i32 0, <2 x i16> %1, i32 0, i16 0) #5
  ret void
}
declare <4 x half> @air.load.implicit_imageblock.v4f16(i32, <2 x i16>, i32, i16) local_unnamed_addr #1
declare void @air.store.implicit_imageblock.v4f16(<4 x half>, i32, <2 x i16>, i32, i16) local_unnamed_addr #2
define internal void @_GLOBAL__sub_I_fc.metal() #3 section "air.static_init" {
  %1 = load i8, ptr addrspace(2) @_Z5boost.MTL_FC_INIT_0_b, align 1, !range !27
  store i8 %1, ptr addrspace(2) @_ZL5boost, align 1
  ret void
}
!air.kernel = !{!9}
!air.function_constants = !{!18}
!9 = !{ptr @tile_fc, !10, !11}
!10 = !{}
!11 = !{!12, !14}
!12 = !{i32 0, !"air.imageblock", !"implicit", !"air.struct_type_info", !13, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"imageblock<Px, layout_implicit>", !"air.arg_name", !"ib"}
!13 = !{i32 0, i32 8, i32 0, !"half4", !"c", !"air.render_target", i32 0}
!14 = !{i32 1, !"air.thread_position_in_threadgroup", !"air.arg_type_name", !"ushort2", !"air.arg_name", !"tid"}
!18 = !{ptr addrspace(2) @_Z5boost.MTL_FC_INIT_0_b, !"bool", !"boost", i32 0}
!27 = !{i8 0, i8 2}
"#;

    fn words(b: &[u8]) -> Vec<u32> { b.chunks_exact(4).map(|c| u32::from_le_bytes(c.try_into().unwrap())).collect() }
    fn translate(text: &str, constant: Option<u8>) -> Result<Vec<u32>, String> {
        let ll = std::ffi::CString::new(text).unwrap(); let stage = std::ffi::CString::new("kernel").unwrap();
        let (idx, size, pay) = ([0u32], [1u32], [constant.unwrap_or(0)]); let payloads = [pay.as_ptr()];
        let (mut out, mut len) = (std::ptr::null_mut(), 0usize); let mut err = [0i8; 2048];
        let n = usize::from(constant.is_some());
        let rc = nvmtl_translate_fc(ll.as_ptr(), stage.as_ptr(), idx.as_ptr(), size.as_ptr(), payloads.as_ptr(), n, &mut out, &mut len, err.as_mut_ptr(), err.len());
        if rc != 0 { return Err(unsafe { CStr::from_ptr(err.as_ptr()) }.to_string_lossy().into_owned()); }
        let w = words(unsafe { std::slice::from_raw_parts(out, len) }); nvmtl_translate_free(out, len); Ok(w)
    }

    #[test]
    fn a_tile_function_with_a_function_constant_specializes_after_the_rewrite() {
        let text = metal2vulkan::rewrite_tile_kernel(TILE_FC, [32, 32], 1).expect("the rewrite keeps the function constant machinery intact");
        assert!(text.contains("@_Z5boost.MTL_FC_INIT_0_b") && text.contains("!air.function_constants"), "the constants survive the rewrite:\n{text}");
        let (on, off) = (translate(&text, Some(1)).expect("boost = true"), translate(&text, Some(0)).expect("boost = false"));
        for m in [&on, &off] { spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2)).validate(m, None).expect("valid"); }
        assert_ne!(on, off, "the two constant values must give two different kernels");
    }
}

// No Rust source under translator/ may hold a path that begins with the shell variable HOME followed by a slash: Rust does not
// expand it, and a test reading such a path can only fail. The literal is assembled here so this file does not match itself.
#[cfg(test)]
mod no_unexpanded_home {
 fn needle() -> String { format!("{}HOME/", '$') }
 fn has_hit(text: &str) -> bool { text.contains(&needle()) }
 fn walk(dir: &std::path::Path, hits: &mut Vec<String>) {
  for e in std::fs::read_dir(dir).unwrap() {
   let p = e.unwrap().path();
   if p.is_dir() { if p.file_name().map_or(false, |n| n != "target" && n != ".git") { walk(&p, hits); } }
   else if p.extension().map_or(false, |x| x == "rs") {
    if let Ok(t) = std::fs::read_to_string(&p) { if has_hit(&t) { hits.push(p.display().to_string()); } }
   }
  }
 }
 #[test] fn the_scan_finds_a_planted_literal() {
  assert!(has_hit(&format!("read(\"{}HOME/x/y.ll\")", '$')), "the scan must see a planted hit");
  assert!(!has_hit("std::env::var(\"HOME\")"), "an env lookup is not a hit");
 }
 #[test] fn no_rust_source_under_translator_holds_it() {
  let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).parent().unwrap();
  let mut hits = Vec::new(); walk(root, &mut hits);
  assert!(hits.is_empty(), "unexpanded HOME path in: {hits:?}");
 }
}
#[cfg(test)]
mod large_stack_tests {
    use super::*;

    // Each frame holds 4 KB the optimiser cannot drop; 2,000 of them is 8 MB, far over a 512 KB thread stack.
    #[inline(never)]
    fn deep(n: u32) -> u32 {
        let pad = [n as u8; 4096];
        let pad = std::hint::black_box(pad);
        if n == 0 { pad[0] as u32 } else { deep(n - 1) + pad[7] as u32 * 0 + 1 }
    }

    #[test]
    fn recursion_that_overflows_a_small_stack_runs_on_the_translation_stack() {
        let r = std::thread::Builder::new().stack_size(512 << 10)
            .spawn(|| on_large_stack(TRANSLATE_STACK_BYTES, || deep(2000)))
            .unwrap().join().expect("the caller thread must survive");
        assert_eq!(r, Ok(2000));
    }

    #[test]
    fn a_panic_in_the_translator_comes_back_as_an_error() {
        let r: Result<(), String> = on_large_stack(TRANSLATE_STACK_BYTES, || panic!("shape the parser did not expect"));
        let e = r.unwrap_err();
        assert!(e.contains("the translator panicked") && e.contains("shape the parser did not expect"), "{e}");
    }

    #[test]
    fn settings_made_on_the_caller_thread_reach_the_translation_thread() {
        let lens = [64u32, 8720];
        nvmtl_translate_set_threadgroup_lengths(lens.as_ptr(), 2);
        nvmtl_translate_set_raster_sample_count(4);
        let seen = on_large_stack(1 << 20, || (threadgroup_lengths(), RSC.with(|c| c.get()))).unwrap();
        nvmtl_translate_set_threadgroup_lengths(std::ptr::null(), 0);
        nvmtl_translate_set_raster_sample_count(0);
        assert_eq!(seen, (vec![(0, 64), (1, 8720)], 4));
    }

    #[test]
    fn samplers_entry_runs_on_large_stack_and_closes_dead_visible_ref() {
        let dead_vis_frag = r#"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx15.0.0"

declare float @unused_vis.MTL_VISIBLE_FN_REF(float) section "air.externally_defined"

define <4 x float> @frag_dead_vis() {
entry:
  ret <4 x float> <float 1.0, float 0.0, float 0.0, float 1.0>
}

!air.fragment = !{!0}
!air.visible_function_references = !{!3}
!0 = !{ptr @frag_dead_vis, !1, !2}
!1 = !{!4}
!2 = !{}
!3 = !{!"air.visible_function_reference", ptr @unused_vis.MTL_VISIBLE_FN_REF, !"unused_vis"}
!4 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
"#;
        let rc = std::thread::Builder::new()
            .stack_size(512 << 10)
            .spawn(move || {
                let ll = std::ffi::CString::new(dead_vis_frag).unwrap();
                let stage = std::ffi::CString::new("fragment").unwrap();
                let j = std::ffi::CString::new(r#"{"constants":{},"samplers":{},"a8_targets":1}"#).unwrap();
                let (mut out, mut len) = (std::ptr::null_mut(), 0usize);
                let mut err = [0 as c_char; 2048];
                let r = unsafe {
                    nvmtl_translate_samplers(
                        ll.as_ptr(),
                        stage.as_ptr(),
                        j.as_ptr(),
                        &mut out,
                        &mut len,
                        err.as_mut_ptr(),
                        err.len(),
                    )
                };
                if r != 0 {
                    let msg = unsafe { CStr::from_ptr(err.as_ptr()) }.to_string_lossy().into_owned();
                    panic!("nvmtl_translate_samplers failed ({r}): {msg}");
                }
                assert!(len > 0 && !out.is_null());
                nvmtl_translate_free(out, len);
                r
            })
            .unwrap()
            .join()
            .expect("small-stack caller thread must survive");
        assert_eq!(rc, 0);
    }

    #[test]
    fn persistent_worker_reuses_stack_across_calls_and_survives_panics() {
        // Track all worker ThreadIds observed across the loop: even if a worker retires at
        // WORKER_MAX_JOBS (64), consecutive calls must still reuse pooled workers extensively.
        let mut seen = std::collections::HashSet::new();
        seen.insert(on_large_stack(TRANSLATE_STACK_BYTES, || std::thread::current().id()).unwrap());
        let mut reused = 0usize;
        for i in 0..32u32 {
            if i % 7 == 3 {
                let err = on_large_stack(TRANSLATE_STACK_BYTES, || -> u32 {
                    nvmtl_translate_set_raster_sample_count(16);
                    panic!("injected shader panic {i}");
                }).unwrap_err();
                assert!(err.contains("the translator panicked") && err.contains("injected shader panic"), "{err}");
            } else {
                let (tid, val, rsc, tg) = on_large_stack(TRANSLATE_STACK_BYTES, || {
                    (std::thread::current().id(), deep(500), RSC.with(|c| c.get()), threadgroup_lengths())
                }).unwrap();
                assert_eq!(val, 500);
                // TLS must never leak from a previous panicking job into the next job.
                assert_eq!(rsc, 0);
                assert!(tg.is_empty());
                if !seen.insert(tid) {
                    reused += 1;
                }
            }
        }
        assert!(reused >= 1, "expected pooled worker thread reuse, got reused={reused}");
    }

    #[test]
    fn reentrant_on_large_stack_runs_inline_without_deadlock() {
        let r = on_large_stack(TRANSLATE_STACK_BYTES, || {
            let outer_tid = std::thread::current().id();
            let inner_ok = on_large_stack(TRANSLATE_STACK_BYTES, || {
                assert_eq!(std::thread::current().id(), outer_tid);
                deep(200)
            }).unwrap();
            let inner_err: Result<(), String> = on_large_stack(TRANSLATE_STACK_BYTES, || panic!("nested boom"));
            (inner_ok, inner_err.unwrap_err())
        }).unwrap();
        assert_eq!(r.0, 200);
        assert!(r.1.contains("nested boom"), "{}", r.1);
    }

    #[test]
    fn parallel_small_stack_callers_share_bounded_worker_pool_cleanly() {
        let handles: Vec<_> = (0..8u32).map(|idx| {
            std::thread::Builder::new().stack_size(512 << 10).spawn(move || {
                let lens = [64 + idx, 128 + idx];
                for iter in 0..8u32 {
                    nvmtl_translate_set_threadgroup_lengths(lens.as_ptr(), 2);
                    nvmtl_translate_set_raster_sample_count(if idx % 2 == 0 { 4 } else { 2 });
                    let (d, rsc, tg) = on_large_stack(TRANSLATE_STACK_BYTES, || {
                        (deep(300), RSC.with(|c| c.get()), threadgroup_lengths())
                    }).unwrap();
                    assert_eq!(d, 300);
                    assert_eq!(rsc, if idx % 2 == 0 { 4 } else { 2 });
                    assert_eq!(tg, vec![(0, 64 + idx), (1, 128 + idx)]);
                    if iter == 3 && idx % 3 == 0 {
                        let e: Result<(), String> = on_large_stack(TRANSLATE_STACK_BYTES, || panic!("burst panic {idx}"));
                        assert!(e.unwrap_err().contains("burst panic"));
                    }
                }
                nvmtl_translate_set_threadgroup_lengths(std::ptr::null(), 0);
                nvmtl_translate_set_raster_sample_count(0);
            }).unwrap()
        }).collect();
        for h in handles {
            h.join().expect("parallel caller must succeed");
        }
    }
}
#[cfg(test)]
mod ffi_guard_tests {
    use super::*;

    extern "C" fn forced_panic(err: *mut c_char, err_len: usize) -> i32 { guarded!(-1, err, err_len, { panic!("forced for the test") }) }
    extern "C" fn no_panic(err: *mut c_char, err_len: usize) -> i32 { guarded!(-1, err, err_len, { 0 }) }

    fn text(buf: &[c_char]) -> String { unsafe { CStr::from_ptr(buf.as_ptr()) }.to_string_lossy().into_owned() }

    #[test]
    fn a_panic_in_an_export_returns_failure_with_a_message() {
        let mut err = [0 as c_char; 256];
        assert_eq!(forced_panic(err.as_mut_ptr(), err.len()), -1);
        assert_eq!(text(&err), "translator panic: forced for the test");
        // the control: a body that does not panic is returned untouched and writes no message
        let mut quiet = [0 as c_char; 16];
        assert_eq!(no_panic(quiet.as_mut_ptr(), quiet.len()), 0);
        assert_eq!(text(&quiet), "");
    }

    #[test]
    fn a_long_error_is_cut_at_a_whole_character() {
        for len in 1..8 {
            let mut err = [1 as c_char; 8];
            unsafe { write_err_text(err.as_mut_ptr(), len, "ab\u{2026}c\u{2026}") };
            let cut = unsafe { CStr::from_ptr(err.as_ptr()) }.to_str().expect("UTF-8");
            assert_eq!(cut, ["", "a", "ab", "ab", "ab", "ab\u{2026}", "ab\u{2026}c"][len - 1]);
        }
    }

    #[test]
    fn a_panic_clears_the_settings_the_next_call_would_inherit() {
        nvmtl_translate_set_raster_sample_count(8);
        let lens = [5u32, 6];
        nvmtl_translate_set_threadgroup_lengths(lens.as_ptr(), 2);
        let mut err = [0 as c_char; 64];
        forced_panic(err.as_mut_ptr(), err.len());
        assert_eq!(RSC.with(|c| c.get()), 0);
        assert!(threadgroup_lengths().is_empty());
    }

    #[test]
    fn junk_input_returns_a_status_and_never_aborts() {
        let mut err = [0 as c_char; 256];
        let (mut out, mut len) = (std::ptr::null_mut::<u8>(), 0usize);
        for junk in ["", "define", "\u{0}garbage ; ModuleID = '", "%%%%\n!!!!"] {
            let ll = std::ffi::CString::new(junk.replace('\u{0}', "")).unwrap();
            let stage = std::ffi::CString::new("fragment").unwrap();
            let rc = nvmtl_translate(ll.as_ptr(), stage.as_ptr(), &mut out, &mut len, err.as_mut_ptr(), err.len());
            assert!(rc == 0 || rc == -1, "translate returned {rc}");
            if rc == 0 { nvmtl_translate_free(out, len); }
        }
    }
}

fn rebase_storage16_ffi(
    data: *const u8,
    len: usize,
    align: u32,
    out: *mut *mut u8,
    out_len: *mut usize,
    mask: *mut u32,
) -> i32 {
    guarded!(-1, std::ptr::null_mut::<c_char>(), 0usize, {
        if data.is_null() || out.is_null() || out_len.is_null() || mask.is_null() {
            return -1;
        }
        unsafe {
            *out = std::ptr::null_mut();
            *out_len = 0;
            *mask = 0;
        }
        let bytes = unsafe { std::slice::from_raw_parts(data, len) };
        match storage_offset::rebase_with_align(bytes, align) {
            Ok(Some((res, bindings))) => {
                let mut boxed = res.into_boxed_slice();
                unsafe {
                    *out = boxed.as_mut_ptr();
                    *out_len = boxed.len();
                    *mask = bindings;
                }
                std::mem::forget(boxed);
                0
            }
            Ok(None) => 1,
            Err(_) => -1,
        }
    })
}

#[no_mangle]
pub unsafe extern "C" fn nvmtl_rebase_storage16(
    data: *const u8,
    len: usize,
    out: *mut *mut u8,
    out_len: *mut usize,
    mask: *mut u32,
) -> i32 {
    rebase_storage16_ffi(data, len, 16, out, out_len, mask)
}

#[no_mangle]
pub unsafe extern "C" fn nvmtl_rebase_storage16_align(
    data: *const u8,
    len: usize,
    align: u32,
    out: *mut *mut u8,
    out_len: *mut usize,
    mask: *mut u32,
) -> i32 {
    rebase_storage16_ffi(data, len, align, out, out_len, mask)
}

#[cfg(test)]
mod r59_fused_lowering_tests {
    use super::*;
    use rspirv::binary::Assemble;
    use spirv_tools::{assembler::Assembler, val::{Validator, ValidatorOptions}};

    fn asm(src: &str) -> Vec<u8> {
        spirv_tools::assembler::create(Some(spirv_tools::TargetEnv::Vulkan_1_2))
            .assemble(src, Default::default())
            .expect("valid test SPIR-V")
            .as_bytes()
            .to_vec()
    }

    fn validate_scalar(b: &[u8]) {
        let w: Vec<u32> = b.chunks_exact(4).map(|c| u32::from_le_bytes(c.try_into().unwrap())).collect();
        let mut o = ValidatorOptions::default();
        o.scalar_block_layout = true;
        spirv_tools::val::create(Some(spirv_tools::TargetEnv::Vulkan_1_2))
            .validate(&w, Some(o))
            .expect("lowered SPIR-V must validate");
    }

    /// Reference implementation reproducing the exact legacy multi-pass `nvmtl_lower_buffer_addresses_ex`
    /// (separate parse/assemble per pass + `metal2vulkan::canonicalize_spirv_bytes`).
    fn legacy_ex_reference(bytes: &[u8], flags: u32) -> Result<(Vec<u8>, [u32; 4]), String> {
        let lin = match linearize::apply(bytes) {
            Ok((v, _)) => v,
            Err(_) => bytes.to_vec(),
        };
        let mut m = rspirv::dr::load_bytes(&lin).map_err(|e| e.to_string())?;
        let lowered = if buffer_addresses::lower_addresses_module(&mut m, 0, &mut Default::default())? {
            // Re-canonicalize via metal2vulkan to verify `canonicalize_rspirv_ids` is bit-identical.
            let raw = words_to_le_bytes(&m.assemble());
            metal2vulkan::canonicalize_spirv_bytes(&raw)?
        } else {
            lin
        };
        let ubo = if flags & 2 != 0 { table_ubo::convert(&lowered)? } else { lowered };
        let (out, rep) = align_guard::guard(&ubo, flags & 1 != 0)?;
        Ok((out, [rep.mask, rep.req, rep.untraceable as u32, rep.accesses]))
    }

    fn call_ex_ffi(bytes: &[u8], flags: u32) -> (Vec<u8>, [u32; 4]) {
        let (mut out, mut len) = (std::ptr::null_mut(), 0usize);
        let mut info = [0u32; 4];
        let mut err = [0 as c_char; 512];
        let rc = unsafe {
            nvmtl_lower_buffer_addresses_ex(
                bytes.as_ptr(), bytes.len(), flags, &mut out, &mut len, info.as_mut_ptr(),
                err.as_mut_ptr(), err.len(),
            )
        };
        assert_eq!(rc, 0, "nvmtl_lower_buffer_addresses_ex(flags={flags:#x}) failed: {}",
            unsafe { CStr::from_ptr(err.as_ptr()) }.to_string_lossy());
        let spv = unsafe { std::slice::from_raw_parts(out, len) }.to_vec();
        nvmtl_translate_free(out, len);
        (spv, info)
    }

    const COMPUTE_DYNAMIC_WIDE_PROMISE: &str = r#"
OpCapability Shader
OpCapability Int64
OpMemoryModel Logical GLSL450
OpEntryPoint GLCompute %main "main" %buf %out %gid %lid
OpExecutionMode %main LocalSize 1 1 1
OpDecorate %sx SpecId 0
OpDecorate %sy SpecId 1
OpDecorate %sz SpecId 2
OpDecorate %wg BuiltIn WorkgroupSize
OpDecorate %lid BuiltIn LocalInvocationId
OpDecorate %gid BuiltIn GlobalInvocationId
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %buf DescriptorSet 0
OpDecorate %buf Binding 0
OpDecorate %out DescriptorSet 0
OpDecorate %out Binding 1
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%ulong = OpTypeInt 64 0
%v3 = OpTypeVector %uint 3
%pin = OpTypePointer Input %v3
%lid = OpVariable %pin Input
%gid = OpVariable %pin Input
%zero = OpConstant %uint 0
%one = OpConstant %uint 1
%two = OpConstant %uint 2
%sx = OpSpecConstant %uint 64
%sy = OpSpecConstant %uint 1
%sz = OpSpecConstant %uint 1
%wg = OpSpecConstantComposite %v3 %sx %sy %sz
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%buf = OpVariable %pb StorageBuffer
%out = OpVariable %pb StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%l3 = OpLoad %v3 %lid
%l0 = OpCompositeExtract %uint %l3 0
%g3 = OpLoad %v3 %gid
%g = OpCompositeExtract %uint %g3 0
%gl = OpUConvert %ulong %g
%c0 = OpUConvert %uint %gl
%m0 = OpIMul %uint %c0 %two
%p0 = OpInBoundsAccessChain %pu %buf %zero %m0
%x0 = OpLoad %uint %p0 Aligned 8
%c1 = OpUConvert %uint %gl
%m1 = OpIMul %uint %c1 %two
%w1 = OpIAdd %uint %one %m1
%p1 = OpInBoundsAccessChain %pu %buf %zero %w1
%x1 = OpLoad %uint %p1
%s0 = OpIAdd %uint %x0 %x1
%s = OpIAdd %uint %s0 %l0
%po = OpAccessChain %pu %out %zero %g
OpStore %po %s
OpReturn
OpFunctionEnd
"#;

    const FRAGMENT_WITH_PROMISE: &str = r#"
OpCapability Shader
OpMemoryModel Logical GLSL450
OpEntryPoint Fragment %main "main" %color %buf
OpExecutionMode %main OriginUpperLeft
OpDecorate %color Location 0
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %buf DescriptorSet 0
OpDecorate %buf Binding 2
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%float = OpTypeFloat 32
%v4f = OpTypeVector %float 4
%pout = OpTypePointer Output %v4f
%color = OpVariable %pout Output
%zero = OpConstant %uint 0
%arr = OpTypeRuntimeArray %float
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pf = OpTypePointer StorageBuffer %float
%buf = OpVariable %pb StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%p = OpAccessChain %pf %buf %zero %zero
%v = OpLoad %float %p Aligned 16
%c = OpCompositeConstruct %v4f %v %v %v %v
OpStore %color %c
OpReturn
OpFunctionEnd
"#;

    const ARGBUF_TABLE_AND_BUFFER: &str = r#"
OpCapability Shader
OpMemoryModel Logical GLSL450
OpEntryPoint Vertex %main "main" %pos %buf %tab
OpDecorate %pos BuiltIn Position
OpDecorate %arr ArrayStride 4
OpDecorate %block Block
OpMemberDecorate %block 0 Offset 0
OpDecorate %buf DescriptorSet 0
OpDecorate %buf Binding 0
OpDecorate %tarr ArrayStride 8
OpDecorate %tblock Block
OpMemberDecorate %tblock 0 Offset 0
OpDecorate %tab DescriptorSet 0
OpDecorate %tab Binding 640
OpDecorate %tab NonWritable
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%float = OpTypeFloat 32
%v2u = OpTypeVector %uint 2
%v4f = OpTypeVector %float 4
%pout = OpTypePointer Output %v4f
%pos = OpVariable %pout Output
%zero = OpConstant %uint 0
%one = OpConstant %uint 1
%c64 = OpConstant %uint 64
%arr = OpTypeRuntimeArray %uint
%block = OpTypeStruct %arr
%pb = OpTypePointer StorageBuffer %block
%pu = OpTypePointer StorageBuffer %uint
%buf = OpVariable %pb StorageBuffer
%tarr = OpTypeRuntimeArray %v2u
%tblock = OpTypeStruct %tarr
%pt = OpTypePointer StorageBuffer %tblock
%tab = OpVariable %pt StorageBuffer
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%sp = OpAccessChain %pu %tab %zero %c64 %zero
%sz = OpLoad %uint %sp
%bp = OpAccessChain %pu %buf %zero %one
%v = OpLoad %uint %bp Aligned 8
%sum = OpIAdd %uint %sz %v
%f = OpConvertUToF %float %sum
%p = OpCompositeConstruct %v4f %f %f %f %f
OpStore %pos %p
OpReturn
OpFunctionEnd
"#;

    const UNTRACEABLE_PSB_PROMISE: &str = r#"
OpCapability Shader
OpCapability Int64
OpCapability PhysicalStorageBufferAddresses
OpExtension "SPV_KHR_physical_storage_buffer"
OpMemoryModel PhysicalStorageBuffer64 GLSL450
OpEntryPoint GLCompute %main "main"
OpExecutionMode %main LocalSize 1 1 1
%void = OpTypeVoid
%uint = OpTypeInt 32 0
%ulong = OpTypeInt 64 0
%addr = OpConstant %ulong 4096
%pu = OpTypePointer PhysicalStorageBuffer %uint
%fn = OpTypeFunction %void
%main = OpFunction %void None %fn
%label = OpLabel
%ptr = OpConvertUToPtr %pu %addr
%x = OpLoad %uint %ptr Aligned 16
OpReturn
OpFunctionEnd
"#;

    #[test]
    fn fused_lowering_matches_legacy_bit_for_bit_across_compute_vertex_fragment_and_argbuf() {
        let gl_vert_1 = translate_one(
            include_str!("../../translator/tests/fixtures/gl/ivec3_uniform_through_float_gep.ll"),
            Stage::Vertex,
        ).unwrap();
        let gl_vert_2 = translate_one(
            include_str!("../../translator/tests/fixtures/gl/sampler2d_param_chosen_by_constant.ll"),
            Stage::Vertex,
        ).unwrap();

        let cases: Vec<(&str, Vec<u8>)> = vec![
            ("compute_dynamic_wide_promise", asm(COMPUTE_DYNAMIC_WIDE_PROMISE)),
            ("compute_no_promise", asm(&COMPUTE_DYNAMIC_WIDE_PROMISE.replace("Aligned 8", ""))),
            ("fragment_with_promise", asm(FRAGMENT_WITH_PROMISE)),
            ("fragment_no_promise", asm(&FRAGMENT_WITH_PROMISE.replace("Aligned 16", ""))),
            ("vertex_argbuf_table", asm(ARGBUF_TABLE_AND_BUFFER)),
            ("vertex_argbuf_no_promise", asm(&ARGBUF_TABLE_AND_BUFFER.replace("Aligned 8", ""))),
            ("untraceable_psb_promise", asm(UNTRACEABLE_PSB_PROMISE)),
            ("gl_vert_ivec3", gl_vert_1),
            ("gl_vert_sampler2d", gl_vert_2),
        ];

        for (name, spv) in &cases {
            for flags in [0u32, 1, 2, 3] {
                let (legacy_spv, legacy_info) = legacy_ex_reference(spv, flags).unwrap();
                let (fused_spv, fused_info) = call_ex_ffi(spv, flags);
                assert_eq!(fused_info, legacy_info, "{name} flags={flags}: info mismatch");
                assert_eq!(fused_spv, legacy_spv, "{name} flags={flags}: SPIR-V byte mismatch vs legacy");
                validate_scalar(&fused_spv);
            }

            // Now verify FLAG_AUTO_CLAMP_ALIGN (0x10):
            // 1-pass call with (base | 0x10) clamps in-pass, zeroes info[0] (mask) and info[2]
            // (untraceable) so callers skip any legacy 2nd pass while preserving pre-clamp
            // info[1] (req) and info[3] (accesses), AND produces byte-for-byte the exact SPIR-V
            // of legacy 2-pass (clamped iff info[0]||info[2]).
            for base in [0u32, 2] {
                let (probe_spv, probe_info) = legacy_ex_reference(spv, base).unwrap();
                let expected_spv = if probe_info[0] != 0 || probe_info[2] != 0 {
                    legacy_ex_reference(spv, base | 1).unwrap().0
                } else {
                    probe_spv
                };
                let (auto_spv, auto_info) = call_ex_ffi(spv, base | FLAG_AUTO_CLAMP_ALIGN);
                assert_eq!(auto_info, [0, probe_info[1], 0, probe_info[3]], "{name} auto_clamp(base={base}): info mismatch");
                assert_eq!(auto_spv, expected_spv, "{name} auto_clamp(base={base}): SPIR-V mismatch vs 2-pass legacy");
                validate_scalar(&auto_spv);

                // Verify the returned module has ZERO remaining alignment promises.
                let (_, recheck) = align_guard::guard(&auto_spv, false).unwrap();
                assert_eq!((recheck.mask, recheck.accesses, recheck.untraceable), (0, 0, false),
                    "{name} auto_clamp(base={base}) left unclamped promise: {recheck:?}");
            }
        }
    }

    #[test]
    fn fused_auto_clamp_reports_promises_on_fragment_compute_and_untraceable() {
        // Compute with wide load (binding 0, Aligned 8):
        let (spv, info) = call_ex_ffi(&asm(COMPUTE_DYNAMIC_WIDE_PROMISE), 2 | FLAG_AUTO_CLAMP_ALIGN);
        assert_eq!(info, [0, 8, 0, 1]);
        validate_scalar(&spv);
        assert_eq!(align_guard::guard(&spv, false).unwrap().1.accesses, 0);

        // Fragment with Aligned 16 on binding 2:
        let (spv, info) = call_ex_ffi(&asm(FRAGMENT_WITH_PROMISE), 2 | FLAG_AUTO_CLAMP_ALIGN);
        assert_eq!(info, [0, 16, 0, 1]);
        validate_scalar(&spv);
        assert_eq!(align_guard::guard(&spv, false).unwrap().1.accesses, 0);

        // Untraceable PSB Aligned 16:
        let (spv, info) = call_ex_ffi(&asm(UNTRACEABLE_PSB_PROMISE), 2 | FLAG_AUTO_CLAMP_ALIGN);
        assert_eq!(info, [0, 16, 0, 1]);
        validate_scalar(&spv);
        assert_eq!(align_guard::guard(&spv, false).unwrap().1.accesses, 0);
    }

    #[test]
    fn fused_g2_inline_and_auto_clamp_matches_legacy_multipass() {
        let spv = asm(FRAGMENT_WITH_PROMISE);
        let (mut out, mut len) = (std::ptr::null_mut(), 0usize);
        let mut info = [0u32; 5];
        let mut err = [0 as c_char; 512];
        let rc = unsafe {
            nvmtl_lower_buffer_addresses_g2(
                spv.as_ptr(), spv.len(), 2 | 4 | FLAG_AUTO_CLAMP_ALIGN, u32::MAX,
                &mut out, &mut len, info.as_mut_ptr(), err.as_mut_ptr(), err.len(),
            )
        };
        assert_eq!(rc, 0);
        let got = unsafe { std::slice::from_raw_parts(out, len) }.to_vec();
        nvmtl_translate_free(out, len);
        validate_scalar(&got);
        // Binding 2 was inlined into the UBO table, so its PSB load disappeared (0 promises left).
        assert_eq!(info[4], 1 << 2, "binding 2 is g2-eligible");
        assert_eq!(align_guard::guard(&got, false).unwrap().1.accesses, 0);
    }

    #[test]
    fn canonicalize_rspirv_ids_is_bit_identical_to_metal2vulkan() {
        for src in [COMPUTE_DYNAMIC_WIDE_PROMISE, FRAGMENT_WITH_PROMISE, ARGBUF_TABLE_AND_BUFFER] {
            let input = asm(src);
            let mut m = rspirv::dr::load_bytes(&input).unwrap();
            let raw = words_to_le_bytes(&m.assemble());
            let expected = metal2vulkan::canonicalize_spirv_bytes(&raw).unwrap();
            buffer_addresses::canonicalize_rspirv_ids(&mut m);
            let actual = words_to_le_bytes(&m.assemble());
            assert_eq!(actual, expected);
        }
    }

    #[test]
    fn single_pass_reflection_matches_reflect_sanitized_and_worker_pool_supports_8() {
        assert_eq!(MAX_POOLED_WORKERS, 8);
        let ll = include_str!("../../translator/tests/fixtures/gl/sampler2d_param_chosen_by_constant.ll");
        let idx = metal2vulkan::float_storage_image_indices(ll, Stage::Vertex);
        let refl = metal2vulkan::reflect_sanitized(ll, Stage::Vertex, Default::default()).unwrap();
        assert_eq!(
            formatless_options_from_indices(&idx, 3),
            formatless_options_from_reflection(&refl, 3),
        );

        // Positive case: compute kernel with a float storage texture at Metal index 0.
        let rw_tex_kernel = r#"
target triple = "air64-apple-macosx15.0.0"

define void @k(ptr addrspace(1) %tex, <2 x i32> %gid) {
entry:
  call void @air.write_texture_2d.v4f32(ptr addrspace(1) %tex, <2 x i32> %gid, i32 0, <4 x float> zeroinitializer)
  ret void
}

declare void @air.write_texture_2d.v4f32(ptr addrspace(1), <2 x i32>, i32, <4 x float>)

!air.kernel = !{!0}
!0 = !{ptr @k, !1, !2}
!1 = !{}
!2 = !{!3, !4}
!3 = !{i32 0, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.write", !"air.arg_type_name", !"texture2d<float, write>", !"air.arg_name", !"tex"}
!4 = !{i32 1, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint2", !"air.arg_name", !"gid"}
"#;
        let idx_rw = metal2vulkan::float_storage_image_indices(rw_tex_kernel, Stage::Kernel);
        assert_eq!(idx_rw, vec![0]);
        assert!(metal2vulkan::has_float_storage_image_bindings(rw_tex_kernel, Stage::Kernel));
        let refl_rw = metal2vulkan::reflect_sanitized(rw_tex_kernel, Stage::Kernel, Default::default()).unwrap();
        assert_eq!(
            formatless_options_from_indices(&idx_rw, 3),
            formatless_options_from_reflection(&refl_rw, 3),
        );
    }

    #[test]
    fn real_air_corpus_sample_fused_and_auto_clamp_match_legacy() {
        // Test real AIR shaders from /Library/GPUBundles/nvmtl/aircache (if present) across vertex/fragment/kernel
        let Ok(rd) = std::fs::read_dir("/Library/GPUBundles/nvmtl/aircache") else { return };
        let mut files: Vec<_> = rd.filter_map(|e| e.ok()).map(|e| e.path()).collect();
        files.sort();
        let mut checked = 0usize;
        for f in files.iter().step_by(31) {
            if checked >= 12 { break; }
            let Ok(ll) = std::fs::read_to_string(f) else { continue };
            for (tag, st) in [("!air.vertex =", Stage::Vertex), ("!air.fragment =", Stage::Fragment), ("!air.kernel =", Stage::Kernel)] {
                if !ll.contains(tag) { continue; }
                let Ok(spv) = translate_one(&ll, st) else { continue };
                let Ok((leg2, leg_info)) = legacy_ex_reference(&spv, 2) else { continue };
                let (fused2, fused_info) = call_ex_ffi(&spv, 2);
                assert_eq!(fused_info, leg_info, "file {:?} info mismatch", f);
                assert_eq!(fused2, leg2, "file {:?} flags=2 byte mismatch", f);

                let expected_auto = if leg_info[0] != 0 || leg_info[2] != 0 {
                    legacy_ex_reference(&spv, 3).unwrap().0
                } else {
                    leg2
                };
                let (auto_spv, auto_info) = call_ex_ffi(&spv, 2 | FLAG_AUTO_CLAMP_ALIGN);
                assert_eq!(auto_info, [0, leg_info[1], 0, leg_info[3]], "file {:?} auto info mismatch", f);
                assert_eq!(auto_spv, expected_auto, "file {:?} auto_clamp byte mismatch", f);
                checked += 1;
                break;
            }
        }
        assert!(checked >= 5, "expected to verify >= 5 real aircache shaders, got {checked}");
    }

    #[test]
    fn r61_retire_flag_and_job_cap_retire_workers_and_prune_exited_slots() {
        let tid_a = on_large_stack_opt(TRANSLATE_STACK_BYTES, true, || std::thread::current().id()).unwrap();
        let tid_b = on_large_stack_opt(TRANSLATE_STACK_BYTES, false, || std::thread::current().id()).unwrap();
        assert_ne!(tid_a, tid_b, "retire=true worker must exit instead of being reused");

        // Verify Exited slots are pruned before checking MAX_POOLED_WORKERS.
        {
            let mut pool = worker_pool().lock().unwrap_or_else(|e| e.into_inner());
            for _ in 0..MAX_POOLED_WORKERS {
                pool.push(PooledWorker {
                    pid: std::process::id(),
                    jobs: 0,
                    slot: std::sync::Arc::new((
                        std::sync::Mutex::new(WorkerState::Exited),
                        std::sync::Condvar::new(),
                    )),
                });
            }
        }
        let _ = on_large_stack_opt(TRANSLATE_STACK_BYTES, false, || std::thread::current().id()).unwrap();
        {
            let pool = worker_pool().lock().unwrap_or_else(|e| e.into_inner());
            let exited_left = pool.iter().filter(|w| {
                let (mtx, _) = &*w.slot;
                mtx.try_lock().is_ok_and(|st| matches!(*st, WorkerState::Exited))
            }).count();
            assert_eq!(exited_left, 0, "Exited slots must be pruned during finish_worker_job");
        }

        // Verify periodic WORKER_MAX_JOBS cap retires a hot worker after 64 jobs.
        let mut saw_retire = false;
        let first_tid = on_large_stack_opt(TRANSLATE_STACK_BYTES, false, || std::thread::current().id()).unwrap();
        for _ in 0..(WORKER_MAX_JOBS + 2) {
            let tid = on_large_stack_opt(TRANSLATE_STACK_BYTES, false, || std::thread::current().id()).unwrap();
            if tid != first_tid {
                saw_retire = true;
                break;
            }
        }
        assert!(saw_retire, "worker must retire after WORKER_MAX_JOBS={WORKER_MAX_JOBS} jobs");
    }

    #[test]
    fn r61_unclampable_pointee_preserves_info_under_auto_clamp_0x10() {
        // Construct a PhysicalStorageBuffer load whose pointee is OpTypeBool (scalar_align == None),
        // with Aligned 8. align_guard cannot clamp it (clamped < accesses), so 0x10 must NOT hide
        // the untraceable/unclamped promise by zeroing info[2].
        let mut m = rspirv::dr::Module::new();
        m.header = Some(rspirv::dr::ModuleHeader::new(16));
        let void = 1;
        let bool_ty = 2;
        let ulong = 3;
        let addr = 4;
        let pbool = 5;
        let fn_ty = 6;
        let main_fn = 7;
        let label = 8;
        let ptr = 9;
        let loaded = 10;
        m.capabilities.push(rspirv::dr::Instruction::new(rspirv::spirv::Op::Capability, None, None, vec![rspirv::dr::Operand::Capability(rspirv::spirv::Capability::Shader)]));
        m.capabilities.push(rspirv::dr::Instruction::new(rspirv::spirv::Op::Capability, None, None, vec![rspirv::dr::Operand::Capability(rspirv::spirv::Capability::Int64)]));
        m.capabilities.push(rspirv::dr::Instruction::new(rspirv::spirv::Op::Capability, None, None, vec![rspirv::dr::Operand::Capability(rspirv::spirv::Capability::PhysicalStorageBufferAddresses)]));
        m.extensions.push(rspirv::dr::Instruction::new(rspirv::spirv::Op::Extension, None, None, vec![rspirv::dr::Operand::LiteralString("SPV_KHR_physical_storage_buffer".into())]));
        m.memory_model = Some(rspirv::dr::Instruction::new(rspirv::spirv::Op::MemoryModel, None, None, vec![
            rspirv::dr::Operand::AddressingModel(rspirv::spirv::AddressingModel::PhysicalStorageBuffer64),
            rspirv::dr::Operand::MemoryModel(rspirv::spirv::MemoryModel::GLSL450),
        ]));
        m.entry_points.push(rspirv::dr::Instruction::new(rspirv::spirv::Op::EntryPoint, None, None, vec![
            rspirv::dr::Operand::ExecutionModel(rspirv::spirv::ExecutionModel::GLCompute),
            rspirv::dr::Operand::IdRef(main_fn),
            rspirv::dr::Operand::LiteralString("main".into()),
        ]));
        m.types_global_values.extend([
            rspirv::dr::Instruction::new(rspirv::spirv::Op::TypeVoid, None, Some(void), vec![]),
            rspirv::dr::Instruction::new(rspirv::spirv::Op::TypeBool, None, Some(bool_ty), vec![]),
            rspirv::dr::Instruction::new(rspirv::spirv::Op::TypeInt, None, Some(ulong), vec![rspirv::dr::Operand::LiteralBit32(64), rspirv::dr::Operand::LiteralBit32(0)]),
            rspirv::dr::Instruction::new(rspirv::spirv::Op::Constant, Some(ulong), Some(addr), vec![rspirv::dr::Operand::LiteralBit64(4096)]),
            rspirv::dr::Instruction::new(rspirv::spirv::Op::TypePointer, None, Some(pbool), vec![
                rspirv::dr::Operand::StorageClass(rspirv::spirv::StorageClass::PhysicalStorageBuffer),
                rspirv::dr::Operand::IdRef(bool_ty),
            ]),
            rspirv::dr::Instruction::new(rspirv::spirv::Op::TypeFunction, None, Some(fn_ty), vec![rspirv::dr::Operand::IdRef(void)]),
        ]);
        let mut func = rspirv::dr::Function::new();
        func.def = Some(rspirv::dr::Instruction::new(rspirv::spirv::Op::Function, Some(void), Some(main_fn), vec![
            rspirv::dr::Operand::FunctionControl(rspirv::spirv::FunctionControl::NONE),
            rspirv::dr::Operand::IdRef(fn_ty),
        ]));
        let mut blk = rspirv::dr::Block::new();
        blk.label = Some(rspirv::dr::Instruction::new(rspirv::spirv::Op::Label, None, Some(label), vec![]));
        blk.instructions.extend([
            rspirv::dr::Instruction::new(rspirv::spirv::Op::ConvertUToPtr, Some(pbool), Some(ptr), vec![rspirv::dr::Operand::IdRef(addr)]),
            rspirv::dr::Instruction::new(rspirv::spirv::Op::Load, Some(bool_ty), Some(loaded), vec![
                rspirv::dr::Operand::IdRef(ptr),
                rspirv::dr::Operand::MemoryAccess(rspirv::spirv::MemoryAccess::ALIGNED),
                rspirv::dr::Operand::LiteralBit32(8),
            ]),
            rspirv::dr::Instruction::new(rspirv::spirv::Op::Return, None, None, vec![]),
        ]);
        func.blocks.push(blk);
        func.end = Some(rspirv::dr::Instruction::new(rspirv::spirv::Op::FunctionEnd, None, None, vec![]));
        m.functions.push(func);

        let spv = words_to_le_bytes(&m.assemble());
        let (_out, info) = call_ex_ffi(&spv, FLAG_AUTO_CLAMP_ALIGN);
        assert_eq!(info[1], 8, "req must stay 8");
        assert_eq!(info[2], 1, "unclamped untraceable promise must NOT be zeroed under 0x10");
        assert_eq!(info[3], 1, "access count must be 1");
    }

    #[test]
    fn r61_reflect_and_fc_entrypoints_run_on_large_stack_from_512kib_thread() {
        let frag = r#"
target datalayout = "e-p:64:64:64-i1:8:8-i8:8:8-i16:16:16-i32:32:32-i64:64:64-f32:32:32-f64:64:64-v16:16:16-v24:32:32-v32:32:32-v48:64:64-v64:64:64-v96:128:128-v128:128:128-v192:256:256-v256:256:256-v512:512:512-v1024:1024:1024-n8:16:32"
target triple = "air64-apple-macosx15.0.0"
define <4 x float> @frag_main() {
entry:
  ret <4 x float> <float 0.25, float 0.5, float 0.75, float 1.0>
}
!air.fragment = !{!0}
!0 = !{ptr @frag_main, !1, !2}
!1 = !{!3}
!2 = !{}
!3 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
"#;
        std::thread::Builder::new().stack_size(512 << 10).spawn(move || {
            let ll = std::ffi::CString::new(frag).unwrap();
            let stage = std::ffi::CString::new("fragment").unwrap();
            let (mut out, mut len) = (std::ptr::null_mut(), 0usize);
            let mut err = [0 as c_char; 512];
            assert_eq!(nvmtl_reflect(ll.as_ptr(), stage.as_ptr(), &mut out, &mut len, err.as_mut_ptr(), err.len()), 0);
            assert!(len > 0 && !out.is_null());
            nvmtl_translate_free(out, len);

            out = std::ptr::null_mut(); len = 0;
            assert_eq!(nvmtl_reflect_fc(ll.as_ptr(), stage.as_ptr(), std::ptr::null(), std::ptr::null(), std::ptr::null(), 0, &mut out, &mut len, err.as_mut_ptr(), err.len()), 0);
            assert!(len > 0 && !out.is_null());
            nvmtl_translate_free(out, len);

            out = std::ptr::null_mut(); len = 0;
            assert_eq!(nvmtl_translate_fc(ll.as_ptr(), stage.as_ptr(), std::ptr::null(), std::ptr::null(), std::ptr::null(), 0, &mut out, &mut len, err.as_mut_ptr(), err.len()), 0);
            assert!(len >= 20 && !out.is_null());
            nvmtl_translate_free(out, len);
        }).unwrap().join().expect("512 KiB caller thread must survive reflect/fc");
    }
}

