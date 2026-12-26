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
// one it is in, see `packages/typst_flutter/rust/src/limits.rs`.

std::thread_local! {
    static IN_JOB: std::cell::Cell<bool> = const { std::cell::Cell::new(false) };
}

/// Whether this thread is in the code of a job whose panic is handed on, and
/// not in the code of the pool.
#[inline]
pub fn may_unwind() -> bool {
    IN_JOB.try_with(std::cell::Cell::get).unwrap_or(false)
}

/// Marks the code until it is dropped.
pub(super) struct Region(bool);

impl Region {
    pub(super) fn job() -> Self {
        Region(IN_JOB.replace(true))
    }

    pub(super) fn pool() -> Self {
        Region(IN_JOB.replace(false))
    }
}

impl Drop for Region {
    fn drop(&mut self) {
        IN_JOB.set(self.0);
    }
}
