//! A memory and time limit for drawing one page.
//!
//! Typst can't be cancelled: a page with a huge loop or formula takes memory
//! until the computer stands still or the phone ends the app. So drawing runs
//! on threads of its own whose allocations are counted. Over the limit the
//! next allocation is refused, which unwinds out of Typst and ends in a
//! message. The rest of the app is not counted and keeps its memory.
//!
//! The threads belong to rayon, whose own code must never unwind: there and in
//! its detached jobs nothing is refused (`rayon_core::mark_with`).

use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;
use std::panic::{AssertUnwindSafe, catch_unwind, resume_unwind};
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicU8, AtomicU32, AtomicU64, Ordering::Relaxed};
use std::sync::{Mutex, OnceLock};
use std::thread::Thread;
use std::time::{Duration, Instant};

pub(crate) const MIB: i64 = 1024 * 1024;

/// What the pages drawn at the same moment may take together. The biggest real documents stay far below it.
const MEMORY: i64 = if cfg!(debug_assertions) {
    256 * MIB
} else if cfg!(any(target_os = "android", target_os = "ios")) {
    1024 * MIB
} else {
    2048 * MIB
};
const TIME: Duration = Duration::from_secs(60);

/// Threads that count alone and report here after this much.
const BATCH: i64 = 256 * 1024;
const BATCH_COUNT: u32 = 1024;

const RUNNING: u8 = 0;
const OUT_OF_MEMORY: u8 = 1;
const OUT_OF_TIME: u8 = 2;
const NOT_NEEDED: u8 = 3;

pub(crate) const TOO_MUCH_MEMORY: &str = "This page needs too much memory to draw";
pub(crate) const TOO_MUCH_TIME: &str = "This page takes too long to draw";
const STOPPED: &str = "This drawing is not needed any more";

/// The drawings that run now.
static ACTIVE: AtomicI64 = AtomicI64::new(0);
/// What this library holds: the drawings, pages on screen, Typst's cache and
/// the files of the vault it was given.
static LIVE: AtomicI64 = AtomicI64::new(0);

/// The thread that readies Typst, see [`ready`].
static READY: OnceLock<Thread> = OnceLock::new();
static READY_WANTED: AtomicBool = AtomicBool::new(false);

struct Budget {
    active: AtomicBool,
    used: AtomicI64,
    memory: AtomicI64,
    /// Milliseconds since [`started`].
    deadline: AtomicU64,
    time: AtomicU64,
    stopped: AtomicU8,
}

impl Budget {
    /// Counts `bytes` and says whether the page may go on.
    fn allows(&self, bytes: i64) -> bool {
        if !self.active.load(Relaxed) {
            return true;
        }
        let used = self.used.fetch_add(bytes, Relaxed) + bytes;
        let live = LIVE.load(Relaxed);
        if self.stopped.load(Relaxed) != RUNNING {
            return false;
        }
        let memory = self.memory.load(Relaxed);
        let late = self.deadline.load(Relaxed).saturating_sub(now()) < self.time.load(Relaxed) / 2;
        if (used > memory / 4 || late) && !READY_WANTED.swap(true, Relaxed) {
            if let Some(thread) = READY.get() {
                thread.unpark();
            }
        }
        // Too much together stops the page that takes more than its share,
        // not a small one beside it.
        let share = (memory / 4).min(memory / ACTIVE.load(Relaxed).max(1));
        let reason = if used > memory || (live > memory && used > share) {
            OUT_OF_MEMORY
        } else if now() > self.deadline.load(Relaxed) {
            OUT_OF_TIME
        } else {
            return true;
        };
        let _ = self
            .stopped
            .compare_exchange(RUNNING, reason, Relaxed, Relaxed);
        false
    }

    fn start(&self, memory: i64, time: Duration) {
        self.used.store(0, Relaxed);
        self.memory.store(memory, Relaxed);
        self.deadline
            .store(now() + time.as_millis() as u64, Relaxed);
        self.time.store(time.as_millis() as u64, Relaxed);
        self.stopped.store(RUNNING, Relaxed);
        ACTIVE.fetch_add(1, Relaxed);
        self.active.store(true, Relaxed);
    }

    /// Why the page was stopped, or [`RUNNING`].
    fn finish(&self) -> u8 {
        self.active.store(false, Relaxed);
        ACTIVE.fetch_sub(1, Relaxed);
        LAST_USED.set(self.used.load(Relaxed));
        self.stopped.load(Relaxed)
    }
}

fn now() -> u64 {
    static STARTED: std::sync::OnceLock<Instant> = std::sync::OnceLock::new();
    STARTED.get_or_init(Instant::now).elapsed().as_millis() as u64
}

thread_local! {
    /// What the last drawing started by this thread left behind.
    static LAST_USED: Cell<i64> = const { Cell::new(0) };
}

/// A thread whose refused allocation unwinds now: what that needs is given.
const UNWINDING: u8 = 2;

/// What the allocator knows of a thread.
struct ThreadState {
    /// The budget of a drawing thread; every other thread has none.
    budget: Cell<Option<&'static Budget>>,
    pending: Cell<(i64, u32)>,
    /// `rayon_core::POOL`, `rayon_core::JOB` or [`UNWINDING`].
    mark: Cell<u8>,
}

/// The state of this thread, or none while the thread ends.
#[cfg(not(any(target_os = "android", other_systems)))]
#[inline]
fn with_state<T>(read: impl FnOnce(&ThreadState) -> T) -> Option<T> {
    thread_local! {
        static STATE: ThreadState = const {
            ThreadState {
                budget: Cell::new(None),
                pending: Cell::new((0, 0)),
                mark: Cell::new(rayon_core::POOL),
            }
        };
    }
    STATE.try_with(read).ok()
}

/// On Android Rust allocates every `thread_local!`, and the allocator would
/// call itself without end. So the state sits behind a key of the system, in
/// memory that is not counted.
/// (`RUSTFLAGS="--cfg other_systems" cargo test --lib` tries this and
/// [`Blocks`] for Apple's systems on Linux.)
#[cfg(any(target_os = "android", other_systems))]
#[inline]
fn with_state<T>(read: impl FnOnce(&ThreadState) -> T) -> Option<T> {
    use std::ffi::c_void;

    unsafe extern "C" {
        fn pthread_key_create(key: *mut u32, end: Option<unsafe extern "C" fn(*mut c_void)>)
        -> i32;
        fn pthread_key_delete(key: u32) -> i32;
        fn pthread_getspecific(key: u32) -> *mut c_void;
        fn pthread_setspecific(key: u32, value: *const c_void) -> i32;
    }
    const LAYOUT: Layout = Layout::new::<ThreadState>();
    const NONE: u32 = u32::MAX;
    static KEY: AtomicU32 = AtomicU32::new(NONE);

    unsafe extern "C" fn end(state: *mut c_void) {
        // SAFETY: allocated below with the same layout, by this thread.
        unsafe { System.dealloc(state.cast(), LAYOUT) };
    }

    // SAFETY: the key is made once (a thread that loses the race deletes its
    // own), its value is null or a state of this thread alone.
    unsafe {
        let mut key = KEY.load(Relaxed);
        if key == NONE {
            let mut made = NONE;
            if pthread_key_create(&mut made, Some(end)) != 0 {
                return None;
            }
            key = match KEY.compare_exchange(NONE, made, Relaxed, Relaxed) {
                Ok(_) => made,
                Err(first) => {
                    pthread_key_delete(made);
                    first
                }
            };
        }
        let mut state = pthread_getspecific(key).cast::<ThreadState>();
        if state.is_null() {
            state = System.alloc(LAYOUT).cast();
            if state.is_null() {
                return None;
            }
            state.write(ThreadState {
                budget: Cell::new(None),
                pending: Cell::new((0, 0)),
                mark: Cell::new(rayon_core::POOL),
            });
            if pthread_setspecific(key, state.cast()) != 0 {
                System.dealloc(state.cast(), LAYOUT);
                return None;
            }
        }
        Some(read(&*state))
    }
}

/// The system allocator, counting.
struct Counting;

#[global_allocator]
static ALLOCATOR: Counting = Counting;

impl Counting {
    /// Whether `bytes` more (or less, when negative) may be taken.
    #[inline]
    fn allows(bytes: i64) -> bool {
        with_state(|state| {
            let budget = state.budget.get();
            let (pending, count) = state.pending.get();
            let pending = pending + bytes;
            if pending.abs() < BATCH
                && count < BATCH_COUNT
                && budget.is_none_or(|budget| budget.stopped.load(Relaxed) == RUNNING)
            {
                state.pending.set((pending, count + 1));
                return true;
            }
            state.pending.set((0, 0));
            LIVE.fetch_add(pending, Relaxed);
            let Some(budget) = budget else {
                return true;
            };
            if budget.allows(pending)
                || bytes <= 0
                || state.mark.get() != rayon_core::JOB
                || panicking()
            {
                return true;
            }
            // Refused, so not taken.
            budget.used.fetch_sub(bytes, Relaxed);
            LIVE.fetch_sub(bytes, Relaxed);
            false
        })
        .unwrap_or(true)
    }
}

/// Whether a fault in Typst itself unwinds, where a refusal would end the app.
fn panicking() -> bool {
    // Reads a `thread_local!`, see `with_state`.
    cfg!(not(target_os = "android")) && std::thread::panicking()
}

/// Where the memory comes from: the system's allocator. On Apple's systems that
/// one keeps big freed blocks as memory of the app, a pile of gigabytes after a
/// growing list, so there big blocks are mapped and unmapped one by one.
struct Blocks;

#[cfg(any(target_vendor = "apple", other_systems))]
impl Blocks {
    const PROT_READ_WRITE: i32 = 1 | 2;
    const MAP_PRIVATE_ANON: i32 = 2 | if cfg!(target_vendor = "apple") {
        0x1000
    } else {
        0x20
    };

    /// Read from the layout alone, so that freeing decides as allocating did.
    #[inline]
    fn big(size: usize, align: usize) -> bool {
        size >= MIB as usize && align <= 4096
    }

    unsafe fn map(size: usize) -> *mut u8 {
        use std::ffi::c_void;
        unsafe extern "C" {
            fn mmap(
                at: *mut c_void,
                size: usize,
                prot: i32,
                flags: i32,
                fd: i32,
                offset: i64,
            ) -> *mut c_void;
        }
        let (prot, flags) = (Self::PROT_READ_WRITE, Self::MAP_PRIVATE_ANON);
        let block = unsafe { mmap(std::ptr::null_mut(), size, prot, flags, -1, 0) };
        if block as isize == -1 {
            return std::ptr::null_mut();
        }
        block.cast()
    }

    unsafe fn unmap(block: *mut u8, size: usize) {
        use std::ffi::c_void;
        unsafe extern "C" {
            fn munmap(at: *mut c_void, size: usize) -> i32;
        }
        unsafe { munmap(block.cast(), size) };
    }
}

// SAFETY: a block is freed the way it was made (see `big`); mapped blocks start
// at a page, which fits every alignment `big` lets through.
#[cfg(any(target_vendor = "apple", other_systems))]
unsafe impl GlobalAlloc for Blocks {
    #[inline]
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        if Self::big(layout.size(), layout.align()) {
            return unsafe { Self::map(layout.size()) };
        }
        unsafe { System.alloc(layout) }
    }

    #[inline]
    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        if Self::big(layout.size(), layout.align()) {
            // Mapped memory is zero.
            return unsafe { Self::map(layout.size()) };
        }
        unsafe { System.alloc_zeroed(layout) }
    }

    #[inline]
    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        if Self::big(layout.size(), layout.align()) {
            return unsafe { Self::unmap(ptr, layout.size()) };
        }
        unsafe { System.dealloc(ptr, layout) }
    }

    #[inline]
    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        let align = layout.align();
        if !Self::big(layout.size(), align) && !Self::big(new_size, align) {
            return unsafe { System.realloc(ptr, layout, new_size) };
        }
        unsafe {
            let new = self.alloc(Layout::from_size_align_unchecked(new_size, align));
            if !new.is_null() {
                std::ptr::copy_nonoverlapping(ptr, new, layout.size().min(new_size));
                self.dealloc(ptr, layout);
            }
            new
        }
    }
}

// SAFETY: every call goes to `System` unchanged.
#[cfg(not(any(target_vendor = "apple", other_systems)))]
unsafe impl GlobalAlloc for Blocks {
    #[inline]
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        unsafe { System.alloc(layout) }
    }

    #[inline]
    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        unsafe { System.alloc_zeroed(layout) }
    }

    #[inline]
    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        unsafe { System.dealloc(ptr, layout) }
    }

    #[inline]
    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        unsafe { System.realloc(ptr, layout, new_size) }
    }
}

// SAFETY: every call goes to `Blocks` unchanged, or returns null, which a
// caller has to expect. Counting neither allocates nor panics.
unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        if !Self::allows(layout.size() as i64) {
            return std::ptr::null_mut();
        }
        unsafe { Blocks.alloc(layout) }
    }

    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        if !Self::allows(layout.size() as i64) {
            return std::ptr::null_mut();
        }
        unsafe { Blocks.alloc_zeroed(layout) }
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        Self::allows(-(layout.size() as i64));
        unsafe { Blocks.dealloc(ptr, layout) }
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        let (old, new) = (layout.size() as i64, new_size as i64);
        // A big block is copied: for a moment both are there.
        let both = new > old && old >= BATCH;
        if !Self::allows(if both { new } else { new - old }) {
            return std::ptr::null_mut();
        }
        let moved = unsafe { Blocks.realloc(ptr, layout, new_size) };
        if both {
            Self::allows(-old);
        }
        moved
    }
}

/// The payload that travels up through Typst.
struct Stopped;

/// A refused allocation unwinds instead of ending the app. Without a budget
/// memory is really gone, and std ends the process as before.
fn on_refused(_: Layout) {
    let over = with_state(|state| {
        let over = state
            .budget
            .get()
            .is_some_and(|budget| budget.stopped.load(Relaxed) != RUNNING);
        if over {
            state.mark.set(UNWINDING);
        }
        over
    });
    if over == Some(true) {
        resume_unwind(Box::new(Stopped));
    }
}

fn set_mark(mark: u8) -> u8 {
    with_state(|state| state.mark.replace(mark)).unwrap_or(rayon_core::POOL)
}

/// Sets the hook, and starts a thread that waits for the first page that gets
/// near its limit. What Typst builds once and keeps (code colours, for example)
/// stays broken until the app restarts when a stop hits while it is built, so
/// that thread builds it in time, without a limit.
fn ready() -> Thread {
    std::alloc::set_alloc_error_hook(on_refused);
    rayon_core::mark_with(set_mark);
    let waiting = || {
        while !READY_WANTED.load(Relaxed) {
            std::thread::park();
        }
        crate::api::typst::draw_everything_once();
    };
    match std::thread::Builder::new()
        .name("typst-ready".into())
        .stack_size(8 * MIB as usize)
        .spawn(waiting)
    {
        Ok(handle) => handle.thread().clone(),
        // Drawing goes on without it.
        Err(_) => std::thread::current(),
    }
}

/// Threads that draw one page at a time, with the budget they count for.
struct Drawers {
    threads: rayon::ThreadPool,
    budget: &'static Budget,
}

impl Drawers {
    fn new() -> Result<Self, String> {
        // Never freed: the threads read it until the process ends, and there
        // are only as many as pages were ever drawn at the same moment.
        let budget: &'static Budget = Box::leak(Box::new(Budget {
            active: AtomicBool::new(false),
            used: AtomicI64::new(0),
            memory: AtomicI64::new(0),
            deadline: AtomicU64::new(0),
            time: AtomicU64::new(0),
            stopped: AtomicU8::new(RUNNING),
        }));
        let threads = rayon::ThreadPoolBuilder::new()
            .thread_name(|index| format!("typst-{index}"))
            .stack_size(8 * MIB as usize)
            .start_handler(move |_| {
                with_state(|state| state.budget.set(Some(budget)));
            })
            .build()
            .map_err(|error| error.to_string())?;
        Ok(Self { threads, budget })
    }
}

/// The drawings that can be stopped by their number.
struct Numbered {
    running: Vec<(u32, &'static Budget)>,
    /// Stopped before they began: they wait for a thread or for their engine.
    stopped: Vec<u32>,
}

static NUMBERED: Mutex<Numbered> = Mutex::new(Numbered {
    running: Vec::new(),
    stopped: Vec::new(),
});

fn numbered() -> std::sync::MutexGuard<'static, Numbered> {
    NUMBERED.lock().unwrap_or_else(|e| e.into_inner())
}

/// A number for [`limited_as`] that no other drawing of this process has.
pub(crate) fn new_number() -> u32 {
    static NEXT: AtomicU32 = AtomicU32::new(1);
    NEXT.fetch_add(1, Relaxed)
}

/// Stops drawing `number`, now or as soon as it begins.
pub(crate) fn stop(number: u32) {
    let mut numbered = numbered();
    let running = numbered.running.iter().find(|(n, _)| *n == number);
    if let Some((_, budget)) = running {
        let _ = budget
            .stopped
            .compare_exchange(RUNNING, NOT_NEEDED, Relaxed, Relaxed);
        return;
    }
    // One that had just ended leaves its number here; that must not add up.
    if numbered.stopped.len() >= 1000 {
        numbered.stopped.remove(0);
    }
    numbered.stopped.push(number);
}

/// Runs `draw` with the limit of this device. The error is a text for the
/// reader when the limit stopped it.
pub(crate) fn limited<T: Send>(draw: impl FnOnce() -> T + Send) -> Result<T, String> {
    limited_to(MEMORY, TIME, draw)
}

/// [`limited`], and [`stop`] ends it when it has a `number`.
pub(crate) fn limited_as<T: Send>(
    number: Option<u32>,
    draw: impl FnOnce() -> T + Send,
) -> Result<T, String> {
    run(MEMORY, TIME, number, draw)
}

pub(crate) fn limited_to<T: Send>(
    memory: i64,
    time: Duration,
    draw: impl FnOnce() -> T + Send,
) -> Result<T, String> {
    run(memory, time, None, draw)
}

fn run<T: Send>(
    memory: i64,
    time: Duration,
    number: Option<u32>,
    draw: impl FnOnce() -> T + Send,
) -> Result<T, String> {
    READY.get_or_init(ready);
    static IDLE: Mutex<Vec<Drawers>> = Mutex::new(Vec::new());

    let idle = IDLE.lock().unwrap_or_else(|e| e.into_inner()).pop();
    let drawers = match idle {
        Some(drawers) => drawers,
        None => Drawers::new()?,
    };
    let budget = drawers.budget;
    budget.start(memory, time);
    if let Some(number) = number {
        let mut numbered = numbered();
        if let Some(at) = numbered.stopped.iter().position(|n| *n == number) {
            numbered.stopped.swap_remove(at);
            budget.stopped.store(NOT_NEEDED, Relaxed);
        }
        numbered.running.push((number, budget));
    }
    let result = catch_unwind(AssertUnwindSafe(|| drawers.threads.install(draw)));
    if let Some(number) = number {
        numbered().running.retain(|(n, _)| *n != number);
    }
    let stopped = budget.finish();
    IDLE.lock().unwrap_or_else(|e| e.into_inner()).push(drawers);

    match (result, stopped) {
        // It was done before anything was refused.
        (Ok(value), _) => Ok(value),
        (Err(_), OUT_OF_MEMORY) => Err(forget(TOO_MUCH_MEMORY)),
        (Err(_), OUT_OF_TIME) => Err(forget(TOO_MUCH_TIME)),
        // Its results so far help the newer drawing of the same page.
        (Err(_), NOT_NEEDED) => Err(STOPPED.to_string()),
        (Err(panic), _) => resume_unwind(panic),
    }
}

/// Typst keeps results for the next drawing; those of a page that was stopped
/// are a waste of the memory it ran out of.
fn forget(reason: &str) -> String {
    comemo::evict(0);
    give_back();
    reason.to_string()
}

/// Drops old results after the page was compiled that this thread asked for.
/// Results are kept for ten more pages, or typing would draw everything again.
/// A page that takes much keeps only its own newest ones.
pub(crate) fn tidy() {
    if LAST_USED.get() > MEMORY / 4 {
        comemo::evict(1);
        give_back();
    } else {
        comemo::evict(10);
    }
}

/// The system keeps freed memory for this app; hand it back.
fn give_back() {
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    {
        unsafe extern "C" {
            fn malloc_zone_pressure_relief(zone: *mut std::ffi::c_void, goal: usize) -> usize;
        }
        // SAFETY: null is every zone, 0 is as much as possible.
        unsafe { malloc_zone_pressure_relief(std::ptr::null_mut(), 0) };
    }
    #[cfg(target_os = "android")]
    {
        unsafe extern "C" {
            fn mallopt(param: i32, value: i32) -> i32;
        }
        // SAFETY: M_PURGE only hands free pages back; an old Android ignores it.
        unsafe { mallopt(-101, 0) };
    }
    #[cfg(all(target_os = "linux", target_env = "gnu"))]
    {
        unsafe extern "C" {
            fn malloc_trim(pad: usize) -> i32;
        }
        // SAFETY: only hands free pages back.
        unsafe { malloc_trim(0) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn memory_over_the_limit_stops_and_is_given_back() {
        for _ in 0..3 {
            let result = limited_to(64 * MIB, TIME, || {
                let mut kept = Vec::new();
                loop {
                    kept.push(vec![1u8; 100_000]);
                }
                #[allow(unreachable_code)]
                kept.len()
            });
            assert_eq!(result, Err(TOO_MUCH_MEMORY.to_string()));
        }
        // The same threads draw the next page.
        assert_eq!(
            limited_to(64 * MIB, TIME, || vec![0u8; 1000].len()),
            Ok(1000)
        );
    }

    #[test]
    fn one_huge_request_is_never_made() {
        let result = limited_to(64 * MIB, TIME, || vec![0u8; 1 << 40].len());
        assert_eq!(result, Err(TOO_MUCH_MEMORY.to_string()));
    }

    #[test]
    fn helper_threads_count_too() {
        use rayon::prelude::*;
        let result = limited_to(64 * MIB, TIME, || {
            (0..10_000)
                .into_par_iter()
                .map(|_| vec![1u8; 100_000])
                .collect::<Vec<_>>()
                .len()
        });
        assert_eq!(result, Err(TOO_MUCH_MEMORY.to_string()));
    }

    #[test]
    fn a_stop_on_many_threads_never_ends_the_app() {
        use rayon::prelude::*;
        for round in 0..200 {
            let result = limited_to(16 * MIB, TIME, || {
                (0..2_000)
                    .into_par_iter()
                    .map(|i| {
                        // Jobs inside jobs, and detached ones as Typst's PDF
                        // export starts them: those always finish.
                        rayon::spawn(move || drop(std::hint::black_box(vec![0u8; 300_000 + i])));
                        (0..50 + round % 7)
                            .into_par_iter()
                            .map(|_| vec![1u8; 1_000])
                            .collect::<Vec<_>>()
                    })
                    .collect::<Vec<_>>()
                    .len()
            });
            assert_eq!(result, Err(TOO_MUCH_MEMORY.to_string()));
        }
    }

    #[test]
    fn memory_freed_by_another_thread_is_counted() {
        let kept = limited_to(4096 * MIB, TIME, || vec![1u8; 100 * MIB as usize]).unwrap();
        assert!(LIVE.load(Relaxed) > 90 * MIB);
        assert!(LAST_USED.get() > 90 * MIB);
        drop(kept);
        // The other tests hold some at the same time.
        let end = Instant::now() + Duration::from_secs(20);
        while LIVE.load(Relaxed) > 90 * MIB {
            assert!(Instant::now() < end, "never counted as freed");
            std::thread::sleep(Duration::from_millis(5));
        }
    }

    #[test]
    fn blocks_keep_their_content_through_every_size() {
        // Around 1 MiB, where Apple's systems change from one way to the other.
        let mut bytes: Vec<u8> = Vec::new();
        for size in [
            1000,
            1 << 20,
            (1 << 20) - 1,
            3 << 20,
            (1 << 20) + 1,
            10,
            5 << 20,
        ] {
            bytes.truncate(size);
            bytes.shrink_to_fit();
            bytes.reserve_exact(size - bytes.len());
            for at in bytes.len()..size {
                bytes.push((at % 251) as u8);
            }
            assert!(
                bytes
                    .iter()
                    .enumerate()
                    .all(|(at, b)| *b == (at % 251) as u8)
            );
        }
        assert!(vec![0u8; 3 << 20].iter().all(|b| *b == 0));
    }

    #[test]
    fn a_drawing_nobody_waits_for_stops() {
        let endless = |number| {
            run(4096 * MIB, TIME, Some(number), || {
                loop {
                    std::hint::black_box(vec![1u8; 100]);
                }
            })
        };
        let (running, waiting, other) = (new_number(), new_number(), new_number());
        // Not begun yet.
        stop(waiting);
        assert_eq!(endless(waiting), Err::<(), _>(STOPPED.to_string()));
        std::thread::scope(|scope| {
            let drawing = scope.spawn(|| endless(running));
            std::thread::sleep(Duration::from_millis(100));
            stop(other);
            assert!(!drawing.is_finished());
            stop(running);
            assert_eq!(drawing.join().unwrap(), Err::<(), _>(STOPPED.to_string()));
        });
    }

    #[test]
    fn two_pages_share_one_limit() {
        let budget = |used| Budget {
            active: AtomicBool::new(true),
            used: AtomicI64::new(used),
            memory: AtomicI64::new(1000 * MIB),
            deadline: AtomicU64::new(u64::MAX),
            time: AtomicU64::new(0),
            stopped: AtomicU8::new(RUNNING),
        };
        // Far more than the other tests use, so they don't disturb it.
        let (big, small) = (budget(900 * MIB), budget(10 * MIB));
        ACTIVE.fetch_add(2, Relaxed);
        LIVE.fetch_add(1100 * MIB, Relaxed);
        let (small_goes_on, big_goes_on) = (small.allows(1), big.allows(1));
        LIVE.fetch_sub(1100 * MIB, Relaxed);
        ACTIVE.fetch_sub(2, Relaxed);
        assert!(small_goes_on);
        assert!(!big_goes_on);
    }

    #[test]
    fn freed_memory_does_not_count() {
        let result = limited_to(64 * MIB, TIME, || {
            (0..10_000).map(|_| vec![1u8; 100_000].len()).sum::<usize>()
        });
        assert_eq!(result, Ok(1_000_000_000));
    }

    #[test]
    fn time_over_the_limit_stops() {
        let result = limited_to(64 * MIB, Duration::from_millis(200), || {
            loop {
                std::hint::black_box(vec![1u8; 100]);
            }
        });
        assert_eq!(result, Err(TOO_MUCH_TIME.to_string()));
    }

    #[test]
    fn a_real_panic_stays_a_panic() {
        let result = catch_unwind(|| limited_to(64 * MIB, TIME, || panic!("a fault in Typst")));
        assert!(result.is_err());
    }
}
