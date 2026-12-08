# parallel_rspec_progress

One progress view for a whole `parallel_rspec` run. It works with the released `parallel_tests` gem and does not patch it.

On a terminal you get a single bar for every example across all processes: green, yellow once something is pending, red after the first failure. Failures print above the bar as they happen. At the end there is one summary: wall-clock time, counts, pending and failure lists, and an `rspec path:line --seed N` line per failure. `puts` from examples stays off that view. A process that dies before it can report still prints the tail of its output.

Requires **Ruby 3.2 or newer**, **parallel_tests 5.x**, and **RSpec 3** (`rspec-core` >= 3.10). CI runs Ruby 3.2, 3.3, and 3.4.

This gem is not published on RubyGems.

## Install

```ruby
# Gemfile
gem "parallel_rspec_progress"
```

```bash
bundle install
```

## Usage

Wrapper (this is the one to use):

```bash
bundle exec parallel_rspec_progress spec -n 10
bundle exec parallel_rspec_progress --mode processes spec -n 10
```

`--mode` is `fuubar` (the default) or `processes` (one line per process, for a stuck worker). Every other argument is passed through to `parallel_rspec`.

```bash
bundle exec parallel_rspec_progress spec -n 10 --only-failures
bundle exec parallel_rspec_progress --help
```

You do not need `--quiet`. The wrapper hides parallel_tests' own `N processes for M specs` line, the final `Took`, and `Tests Failed`, and prints the bar and one summary instead.

When stdout is not a terminal (CI, a pipe), the bar becomes a `.` / `F` / `*` stream plus the same summary.

Formatter-only, if you would rather not use the wrapper: add this to `.rspec_parallel` and keep the gem in the bundle.

```
--require parallel_rspec_progress/child_hook
--format ParallelRspecProgress::EventFormatter
```

```bash
bundle exec parallel_rspec spec -n 10 --quiet
PARALLEL_RSPEC_PROGRESS_MODE=processes bundle exec parallel_rspec spec -n 10 --quiet
```

`--quiet` matters in this mode. Without it, parallel_tests still prints its banner and `Took` line around the bar. It also still prints `Tests Failed` after the summary, because that line comes from the runner, not from the formatter.

## What you see

`demo/spec` is a 10-process suite: passing examples, two failures, one pending, a `puts`/`warn`, a failing `before(:suite)`, a file that raises while loading, and a file that calls `exit!`.

```bash
bundle exec parallel_rspec_progress demo/spec -n 10
```

Failures print above the bar as they happen. The final frame of one run:

```
Progress: |██████████████████████████░░░|  90% (10/11, 2 failed, 1 pending) Time: 00:01,  ETA: 00:00

Finished in 0.98 seconds (wall clock, slowest load 0.12 seconds)
Randomized with per-process seeds (rerun commands include the seed)
10 examples, 2 failures, 1 pending, 2 errors occurred outside of examples, 1 example not run

Failed examples:

rspec ./spec/fail_invoice_spec.rb:4 --seed 26530 # invoice totals the line items
rspec ./spec/fail_login_spec.rb:4 --seed 4040 # login rejects a bad password
```

The bar stays short of 100% because the `before(:suite)` example never ran. `puts` / `warn` from the noisy example are not on the screen. `worker exploded` from the `exit!` file is. The same suite under `parallel_rspec spec -n 10 --quiet` prints a seed, a dot stream, and a `Finished in` block per process, with `worker exploded` sitting in the middle of the dots.

## How stdout is captured

`parallel_tests` prints each child's stdout as it arrives. That is what tears a progress bar apart, and the released gem has no hook to stop it.

The wrapper injects `-r parallel_rspec_progress/child_hook` and `--format ParallelRspecProgress::EventFormatter`. The hook redirects file descriptors 1 and 2 onto a per-process capture file before any example code runs, so `puts`, warnings, and Ruby crash output never reach the runner. The formatter appends one JSON object per RSpec event to a log named by `PARALLEL_RSPEC_PROGRESS_LOG`. The wrapper tails those logs and draws the screen. It exits with parallel_tests' status.

A child that disappears without a formatter `close` (`exit!`, `SIGKILL`) is noticed because its pid file goes dead. The wrapper then prints the last 40 lines of that capture file. `SIGINT` and `SIGTERM` are not dumped, so Ctrl-C does not replay every example's output.

`Run options:` filter banners are dropped inside the formatter. They are announcements, not failures. A failing `before(:suite)` or a file that fails to load is a `message` notification; those are printed when they happen and again in the summary.

## Limitations

- RSpec only. The wrapper always runs `parallel_tests --type rspec`.
- `--serialize-stdout` is rejected. Replaying child output at the end fights the bar.
- Example stdout and stderr are swallowed, including `puts`, deprecation warnings, `--profile` text, and the text summary from tools such as SimpleCov. Formatters that write files (JUnit, RuntimeLogger, SimpleCov HTML) still run.
- `--verbose-rerun-command` can omit the seed. parallel_tests reads the seed from the child's stdout, which this gem intentionally does not forward. The summary's rerun lines still include the seed.
- Each process keeps its own RSpec seed unless you pass `--seed`. Rerun lines include that process's seed when RSpec actually randomized.
- `--test-file-limit` can make the total grow when a later batch loads, so the percent may step backward. parallel_tests already documents that option as buggy.
- Not example-level splitting. Groups are still files.
- Formatter-only mode renders inside one worker. If that worker is `SIGKILL`ed, a sibling prints the summary at the end but the live bar stops. The wrapper does not have this problem. Formatter-only also leaves parallel_tests' `Tests Failed` line after the summary.
- Windows is untested. The channel is a file, not a socket, so it can work there; it has only been run on Linux.

## What an upstream hook would still improve

A small callback in `ParallelTests::Test::Runner` around the child pipe would remove the remaining gaps:

- the numeric exit status of a child that never reaches `at_exit` (`exit!`, a segfault)
- the per-process seed, which parallel_tests currently parses out of stdout
- crash output written before Ruby runs (a failure of `bin/rspec` itself)

Redirecting the descriptors from inside the child covers Ruby-level output. It cannot see bytes the process never got a chance to write, and it cannot tell parallel_tests the seed it already knows.

## Development

```bash
bundle install
bundle exec rspec
bundle exec rubocop
bundle exec rake demo
```
