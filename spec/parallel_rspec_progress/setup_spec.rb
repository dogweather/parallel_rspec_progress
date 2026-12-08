# frozen_string_literal: true

require "spec_helper"

RSpec.describe ParallelRspecProgress::Setup do
  it "does not hang when the coordinator forks" do
    Dir.mktmpdir do |dir|
      pidfile = File.join(dir, "pids.json")
      setup = File.expand_path("../../lib/parallel_rspec_progress/setup.rb", __dir__)
      code = <<~RUBY
        require #{setup.inspect}
        ENV["PARALLEL_RSPEC_PROGRESS_DIR"] = #{dir.inspect}
        ENV["PARALLEL_PID_FILE"] = #{pidfile.inspect}
        ENV.delete("PARALLEL_RSPEC_PROGRESS_WRAPPER")
        ParallelRspecProgress::Setup.install!
        File.write(ENV.fetch("PARALLEL_PID_FILE"), [Process.pid].to_json)
        child = fork {}
        Process.wait(child)
      RUBY
      pid = Process.spawn(
        { "PARALLEL_RSPEC_PROGRESS_WRAPPER" => nil },
        Gem.ruby, "-e", code,
        pgroup: true, out: File::NULL, err: File::NULL
      )
      status = nil
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
      loop do
        waited = Process.wait2(pid, Process::WNOHANG)
        if waited
          status = waited.last
          break
        end
        if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
          Process.kill("KILL", -pid)
          Process.wait2(pid)
          raise "coordinator fork did not exit"
        end
        sleep 0.05
      end

      expect(status.exitstatus).to eq(0)
    end
  end

  describe ".slot_from_env" do
    it "maps parallel_tests TEST_ENV_NUMBER onto a 0-based slot" do
      expect(described_class.slot_from_env({})).to eq(0)
      expect(described_class.slot_from_env("TEST_ENV_NUMBER" => "")).to eq(0)
      expect(described_class.slot_from_env("TEST_ENV_NUMBER" => "1")).to eq(0)
      expect(described_class.slot_from_env("TEST_ENV_NUMBER" => "2")).to eq(1)
      expect(described_class.slot_from_env("TEST_ENV_NUMBER" => "10")).to eq(9)
    end
  end

  it "sends puts and warn to the capture file and stays quiet on the pipe" do
    hook = File.expand_path("../../lib/parallel_rspec_progress/child_hook.rb", __dir__)
    Dir.mktmpdir do |dir|
      env = {
        "PARALLEL_RSPEC_PROGRESS_DIR" => dir,
        "PARALLEL_RSPEC_PROGRESS_WRAPPER" => "1",
        "TEST_ENV_NUMBER" => "3"
      }
      output = IO.popen(env, [Gem.ruby, "-r", hook, "-e", 'puts "OUT"; warn "ERR"'], err: %i[child out], &:read)

      expect(output).not_to include("OUT")
      expect(output).not_to include("ERR")
      capture = File.read(File.join(dir, "capture-2.log"))
      expect(capture).to include("OUT")
      expect(capture).to include("ERR")
      events = File.read(File.join(dir, "events-2.jsonl"))
      expect(events).to include("hello")
    end
  end
end
