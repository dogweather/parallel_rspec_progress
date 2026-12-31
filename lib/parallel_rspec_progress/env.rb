# frozen_string_literal: true

module ParallelRspecProgress
  # Set on each child to the JSON-lines file that child appends to.
  LOG_ENV = "PARALLEL_RSPEC_PROGRESS_LOG"

  # Directory the wrapper creates. Formatter-only mode derives one from the parent pid.
  DIR_ENV = "PARALLEL_RSPEC_PROGRESS_DIR"

  # "1" when the wrapper process is rendering. Children must not also draw.
  WRAPPER_ENV = "PARALLEL_RSPEC_PROGRESS_WRAPPER"

  # Optional 0-based slot. Without it, the slot is derived from TEST_ENV_NUMBER.
  SLOT_ENV = "PARALLEL_RSPEC_PROGRESS_SLOT"

  # Formatter-only mode: "fuubar" (default) or "processes".
  MODE_ENV = "PARALLEL_RSPEC_PROGRESS_MODE"
end
