# Changelog

## 0.1.0 - 2026-12-07

### Added

- `parallel_rspec_progress`, a wrapper around the released `parallel_tests` gem that draws one fuubar-style bar for the whole RSpec suite (or one line per process), prints failures as they happen, and finishes with a single summary.
- Formatter-only mode via `.rspec_parallel`, for runs that should not go through the wrapper.
- Non-tty output: a `.` / `F` / `*` stream plus the same summary.
