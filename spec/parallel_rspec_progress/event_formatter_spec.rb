# frozen_string_literal: true

require "spec_helper"
require "json"
require "open3"

RSpec.describe ParallelRspecProgress::EventFormatter do
  def formatter_path
    File.expand_path("../../lib/parallel_rspec_progress/event_formatter.rb", __dir__)
  end

  def run_rspec(example_code)
    Dir.mktmpdir do |dir|
      spec = File.join(dir, "example_spec.rb")
      log = File.join(dir, "progress.jsonl")
      File.write(spec, example_code)
      command = [
        Gem.ruby, "-S", "rspec",
        "-r", formatter_path,
        "--format", "ParallelRspecProgress::EventFormatter",
        "--order", "random",
        spec
      ]
      env = { "HOME" => dir, "PARALLEL_RSPEC_PROGRESS_LOG" => log }
      output, status = Open3.capture2e(env, *command, chdir: dir)
      events = File.exist?(log) ? File.readlines(log).map { |line| JSON.parse(line) } : []
      [events, output, status.exitstatus]
    end
  end

  it "emits one structured event per example and stays off stdout" do
    events, output, status = run_rspec(<<~RUBY)
      RSpec.describe "suite" do
        it "passes" do
          expect(1).to eq(1)
        end

        it "waits" do
          pending "not yet"
          expect(1).to eq(2)
        end

        it "fails" do
          expect(1).to eq(2)
        end
      end
    RUBY

    types = events.map { |event| event.fetch("type") }
    expect(types).to include("start", "passed", "pending", "failed", "close")
    expect(types.count("passed")).to eq(1)
    expect(types.count("pending")).to eq(1)
    expect(types.count("failed")).to eq(1)

    start = events.find { |event| event["type"] == "start" }
    expect(start["count"]).to eq(3)

    failure = events.find { |event| event["type"] == "failed" }
    expect(failure["description"]).to eq("suite fails")
    expect(failure["location"]).to include("example_spec.rb")
    expect(failure["formatted"]).to include("Failure/Error")
    expect(failure["seed"]).to be_a(Integer)

    pending_event = events.find { |event| event["type"] == "pending" }
    expect(pending_event["message"]).to eq("not yet")

    expect(output).not_to include("Run options:")
    expect(output).not_to include("Finished in")
    expect(status).to eq(1)
  end

  it "forwards errors that are not tied to an example and hides filter banners" do
    events, _output, status = run_rspec(<<~RUBY)
      RSpec.configure do |config|
        config.before(:suite) { raise "suite blew up" }
        config.filter_run_excluding slow: true
      end

      RSpec.describe "boot" do
        it "works" do
          expect(1).to eq(1)
        end
      end
    RUBY

    message = events.find { |event| event["type"] == "message" && event["diagnostic"] }
    expect(message["message"]).to include("suite blew up")
    expect(message["message"]).to include("before(:suite)")
    expect(events).not_to include(include("message" => a_string_starting_with("Run options:")))

    summary = events.find { |event| event["type"] == "summary" }
    expect(summary["errors_outside"]).to eq(1)
    expect(events.map { |event| event["type"] }).to include("close")
    expect(status).not_to eq(0)
  end

  it "refuses to run without the progress log path" do
    key = ParallelRspecProgress::LOG_ENV
    previous = ENV[key]
    ENV.delete(key)
    expect { described_class.new(StringIO.new) }.to raise_error(ArgumentError, /PARALLEL_RSPEC_PROGRESS_LOG/)
  ensure
    ENV[key] = previous if previous
  end
end
