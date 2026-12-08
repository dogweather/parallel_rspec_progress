# frozen_string_literal: true

require "rspec/core/rake_task"
require "rubocop/rake_task"

RSpec::Core::RakeTask.new(:spec)
RuboCop::RakeTask.new

desc "Run the demo suite (10 processes, failures, pending, noise, crash)"
task :demo do
  sh "bundle exec parallel_rspec_progress demo/spec -n 10"
end

task default: %i[spec rubocop]
