# frozen_string_literal: true

require_relative "setup"

# rspec -r target. Must run for its side effects (fd redirect + event log).
ParallelRspecProgress::Setup.install!
