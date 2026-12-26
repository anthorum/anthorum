# rayon-core 1.13.0, one change

From crates.io, unchanged apart from this (licences beside it):

- `src/unwind.rs`: `mark_with` takes a function that is told whether a thread
  runs a job, whose panic is handed on, or the code of the pool, where a panic
  ends the process. The regions are marked in `job.rs`, `registry.rs` and
  `spawn/mod.rs`.
- Its tests and dev-dependencies are left out.

Why: the memory limit (`../../src/limits.rs`) may refuse an allocation only
where unwinding is allowed. With a newer rayon-core, copy it here and mark the
same places (`grep -rn Region src`).
