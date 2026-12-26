//! A memory and time limit for drawing one page.
//!
//! Typst can't be cancelled: a page with a huge loop or formula takes memory
//! until the computer stands still or the phone ends the app. So drawing runs
//! on threads of its own whose allocations are counted. Over the limit the
//! next allocation is refused, which unwinds out of Typst and ends in a
//! message. The rest of the app is not counted and keeps its memory.
//!
//! The threads belong to rayon, whose own code must never unwind: there and in
//! its detached jobs nothing is refused (`rayon_core::may_unwind`).

use std::alloc::{GlobalAlloc, Layout, System};
use std::cell::Cell;
use std::panic::{AssertUnwindSafe, catch_unwind, resume_unwind};
use std::sync::atomic::{AtomicBool, AtomicI64, AtomicU8, AtomicU64, Ordering::Relaxed};
use std::sync::{Mutex, OnceLock};
use std::thread::Thread;
use std::time::{Duration, Instant};

pub(crate) const MIB: i64 = 1024 * 1024;

/// What the pages drawn at the same moment may take together. The biggest real documents stay far below it.
const MEMORY: i64 = if cfg!(test) {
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

pub(crate) const TOO_MUCH_MEMORY: &str = "This page needs too much memory to draw";
pub(crate) const TOO_MUCH_TIME: &str = "This page takes too long to draw";

/// The drawings that run now, and what they use together.
static ACTIVE: AtomicI64 = AtomicI64::new(0);
static TOTAL: AtomicI64 = AtomicI64::new(0);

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
        let total = TOTAL.fetch_add(bytes, Relaxed) + bytes;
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
        let share = memory / ACTIVE.load(Relaxed).max(1);
        let reason = if used > memory || (total > memory && used > share) {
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
        TOTAL.fetch_sub(self.used.load(Relaxed), Relaxed);
        if ACTIVE.fetch_sub(1, Relaxed) == 1 {
            // What a thread counted in between would add up over days.
            TOTAL.store(0, Relaxed);
        }
        self.stopped.load(Relaxed)
    }
}

fn now() -> u64 {
    static STARTED: std::sync::OnceLock<Instant> = std::sync::OnceLock::new();
    STARTED.get_or_init(Instant::now).elapsed().as_millis() as u64
}

thread_local! {
    /// The budget of a drawing thread; every other thread has none.
    static BUDGET: Cell<Option<&'static Budget>> = const { Cell::new(None) };
    static PENDING: Cell<(i64, u32)> = const { Cell::new((0, 0)) };
    /// The stop has begun on this thread: what unwinding needs is given.
    static STOPPING: Cell<bool> = const { Cell::new(false) };
}

/// The system allocator, counting on the drawing threads.
struct Counting;

#[global_allocator]
static ALLOCATOR: Counting = Counting;

impl Counting {
    /// Whether `bytes` more (or less, when negative) may be taken.
    #[inline]
    fn allows(bytes: i64) -> bool {
        let Ok(Some(budget)) = BUDGET.try_with(Cell::get) else {
            return true;
        };
        let (pending, count) = PENDING.get();
        let pending = pending + bytes;
        if pending.abs() < BATCH && count < BATCH_COUNT && budget.stopped.load(Relaxed) == RUNNING {
            PENDING.set((pending, count + 1));
            return true;
        }
        PENDING.set((0, 0));
        budget.allows(pending) || bytes <= 0 || Self::unwinding() || !rayon_core::may_unwind() || {
            // Refused, so not taken.
            budget.used.fetch_sub(bytes, Relaxed);
            TOTAL.fetch_sub(bytes, Relaxed);
            false
        }
    }

    fn unwinding() -> bool {
        if std::thread::panicking() {
            STOPPING.set(false);
            return true;
        }
        STOPPING.get()
    }
}

// SAFETY: every call goes to `System` unchanged, or returns null, which a
// caller has to expect. Counting neither allocates nor panics.
unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        if !Self::allows(layout.size() as i64) {
            return std::ptr::null_mut();
        }
        unsafe { System.alloc(layout) }
    }

    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        if !Self::allows(layout.size() as i64) {
            return std::ptr::null_mut();
        }
        unsafe { System.alloc_zeroed(layout) }
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        Self::allows(-(layout.size() as i64));
        unsafe { System.dealloc(ptr, layout) }
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        if !Self::allows(new_size as i64 - layout.size() as i64) {
            return std::ptr::null_mut();
        }
        unsafe { System.realloc(ptr, layout, new_size) }
    }
}

/// The payload that travels up through Typst.
struct Stopped;

/// A refused allocation unwinds instead of ending the app. Without a budget
/// memory is really gone, and std ends the process as before.
fn on_refused(_: Layout) {
    let over = BUDGET
        .try_with(Cell::get)
        .ok()
        .flatten()
        .is_some_and(|budget| budget.stopped.load(Relaxed) != RUNNING);
    if over {
        STOPPING.set(true);
        resume_unwind(Box::new(Stopped));
    }
}

/// Sets the hook, and starts a thread that waits for the first page that gets
/// near its limit. What Typst builds once and keeps (code colours, for example)
/// stays broken until the app restarts when a stop hits while it is built, so
/// that thread builds it in time, without a limit.
fn ready() -> Thread {
    std::alloc::set_alloc_error_hook(on_refused);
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
            .start_handler(move |_| BUDGET.set(Some(budget)))
            .build()
            .map_err(|error| error.to_string())?;
        Ok(Self { threads, budget })
    }
}

/// Runs `draw` with the limit of this device. The error is a text for the
/// reader when the limit stopped it.
pub(crate) fn limited<T: Send>(draw: impl FnOnce() -> T + Send) -> Result<T, String> {
    limited_to(MEMORY, TIME, draw)
}

pub(crate) fn limited_to<T: Send>(
    memory: i64,
    time: Duration,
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
    let result = catch_unwind(AssertUnwindSafe(|| drawers.threads.install(draw)));
    let stopped = budget.finish();
    IDLE.lock().unwrap_or_else(|e| e.into_inner()).push(drawers);

    match (result, stopped) {
        // It was done before anything was refused.
        (Ok(value), _) => Ok(value),
        (Err(_), OUT_OF_MEMORY) => Err(forget(TOO_MUCH_MEMORY)),
        (Err(_), OUT_OF_TIME) => Err(forget(TOO_MUCH_TIME)),
        (Err(panic), _) => resume_unwind(panic),
    }
}

/// Typst keeps results for the next drawing; those of a page that was stopped
/// are a waste of the memory it ran out of.
fn forget(reason: &str) -> String {
    comemo::evict(0);
    reason.to_string()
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
        TOTAL.fetch_add(1100 * MIB, Relaxed);
        let (small_goes_on, big_goes_on) = (small.allows(1), big.allows(1));
        TOTAL.fetch_sub(1100 * MIB, Relaxed);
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
