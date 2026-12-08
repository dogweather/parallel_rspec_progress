# frozen_string_literal: true

require "spec_helper"

RSpec.describe ParallelRspecProgress::Setup do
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
