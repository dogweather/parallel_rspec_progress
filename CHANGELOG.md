# Changelog

## 0.1.0 - 2026-12-07

### Added

- `parallel_rspec_progress`, a wrapper around the released `parallel_tests` gem that draws one fuubar-style bar for the whole RSpec suite (or one line per process), prints failures as they happen, and finishes with a single summary.
- Formatter-only mode via `.rspec_parallel`, for runs that should not go through the wrapper.
- Non-tty output: a `.` / `F` / `*` stream plus the same summary.

### Fixed

- `parallel_rspec_progress -n 2 -- spec` keeps the formatter options in front of `--`, so they are not treated as spec files.
- The live bar learns the suite total when parallel_tests prints it, instead of waiting until the run ends.
- An empty pid file no longer stops the progress reader.
- `fork` inside the coordinating process does not deadlock formatter-only mode.
- A later `--test-file-limit` batch can still report a crash after an earlier batch on the same slot exited.
