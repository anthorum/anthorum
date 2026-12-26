//! Package up unwind recovery. Note that if you are in some sensitive
//! place, you can use the `AbortIfPanic` helper to protect against
//! accidental panics in the rayon code itself.

use std::any::Any;
use std::panic::{self, AssertUnwindSafe};
use std::thread;

/// Executes `f` and captures any panic, translating that panic into a
/// `Err` result. The assumption is that any panic will be propagated
/// later with `resume_unwinding`, and hence `f` can be treated as
/// exception safe.
pub(super) fn halt_unwinding<F, R>(func: F) -> thread::Result<R>
where
    F: FnOnce() -> R,
{
    panic::catch_unwind(AssertUnwindSafe(func))
}

pub(super) fn resume_unwinding(payload: Box<dyn Any + Send>) -> ! {
    panic::resume_unwind(payload)
}

pub(super) struct AbortIfPanic;

impl Drop for AbortIfPanic {
    fn drop(&mut self) {
        eprintln!("Rayon: detected unexpected panic; aborting");
        ::std::process::abort();
    }
}

// Anthorum: code that runs a job may unwind (a panic there is caught and handed
// on); the pool's own code may not. A refused allocation needs to know which
// one it is in, see `packages/typst_flutter/rust/src/limits.rs`. That file keeps
// the mark itself, because it is read inside the allocator, where Android's
// `thread_local!` can't be used.

/// Sets the mark of this thread and returns the one before.
pub type SetMark = fn(u8) -> u8;

/// The code of the pool.
pub const POOL: u8 = 0;
/// The code of a job whose panic is handed on.
pub const JOB: u8 = 1;

static SET_MARK: std::sync::OnceLock<SetMark> = std::sync::OnceLock::new();

/// Tells the pool where to put the mark. Only the first call counts.
pub fn mark_with(set: SetMark) {
    let _ = SET_MARK.set(set);
}

fn mark(mark: u8) -> u8 {
    SET_MARK.get().map_or(POOL, |set| set(mark))
}

/// Marks the code until it is dropped.
pub(super) struct Region(u8);

impl Region {
    pub(super) fn job() -> Self {
        Region(mark(JOB))
    }

    pub(super) fn pool() -> Self {
        Region(mark(POOL))
    }
}

impl Drop for Region {
    fn drop(&mut self) {
        mark(self.0);
    }
}
