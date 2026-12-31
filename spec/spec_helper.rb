# frozen_string_literal: true

require "parallel_rspec_progress"
require "parallel_rspec_progress/setup"

module ANSIHelpers
  def strip_ansi(text)
    text.to_s.gsub(/\e\[[\d;]*[A-Za-z]/, "")
  end
end

RSpec.configure do |config|
  config.disable_monkey_patching!
  config.expect_with :rspec do |expectations|
    expectations.syntax = :expect
  end
  config.include ANSIHelpers
  config.order = :defined
  config.after do
    ParallelRspecProgress::EventFormatter.release! if defined?(ParallelRspecProgress::EventFormatter)
  end
end
