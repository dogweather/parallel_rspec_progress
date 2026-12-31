# frozen_string_literal: true

require_relative "lib/parallel_rspec_progress/version"

Gem::Specification.new do |spec|
  spec.name = "parallel_rspec_progress"
  spec.version = ParallelRspecProgress::VERSION
  spec.authors = ["Robb Shecter"]
  spec.email = ["robb@dogweather.dev"]
  spec.summary = "One progress view for a whole parallel_rspec run"
  spec.description = <<~TEXT
    A fuubar-style progress bar for the released parallel_tests gem.
    parallel_rspec_progress does not modify parallel_tests. It injects a
    formatter, keeps example output off the terminal, and prints one summary.
  TEXT
  spec.homepage = "https://github.com/dogweather/parallel_rspec_progress"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2.0"
  spec.files = Dir["lib/**/*", "exe/**/*", "LICENSE", "README.md", "CHANGELOG.md"]
  spec.bindir = "exe"
  spec.executables = ["parallel_rspec_progress"]
  spec.require_paths = ["lib"]
  spec.metadata = {
    "homepage_uri" => spec.homepage,
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/master/CHANGELOG.md",
    "rubygems_mfa_required" => "true"
  }

  spec.add_dependency "parallel_tests", "~> 5.0"
  spec.add_dependency "rspec-core", ">= 3.10", "< 4"

  spec.add_development_dependency "rspec", "~> 3.13"
  spec.add_development_dependency "rubocop", "~> 1.69"
end
