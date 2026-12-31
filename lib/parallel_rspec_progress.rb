# frozen_string_literal: true

require_relative "parallel_rspec_progress/version"
require_relative "parallel_rspec_progress/env"

# Unified whole-suite progress for stock parallel_tests (parallel_rspec).
# The wrapper in CLI is the supported entry point. Children loaded via
# child_hook.rb report JSON events and keep their own stdout off the terminal.
module ParallelRspecProgress
  class Error < StandardError; end
end

require_relative "parallel_rspec_progress/cli"
