# frozen_string_literal: true

require "spec_helper"
require "json"

RSpec.describe ParallelRspecProgress::Reporter do
  def with_reporter(processes: 1)
    Dir.mktmpdir do |dir|
      output = StringIO.new
      reporter = described_class.new(
        directory: dir,
        mode: :fuubar,
        output: output,
        tty: false,
        color: false,
        processes: processes
      )
      reporter.start
      yield reporter, dir, output
    end
  end

  it "prints the capture tail when a child dies without a close event" do
    with_reporter do |reporter, dir, output|
      pid = Process.spawn("true")
      Process.wait(pid)
      File.write(File.join(dir, "pid-0.txt"), pid.to_s)
      File.write(File.join(dir, "capture-0.log"), "syntax error, unexpected end-of-input\n")
      File.write(
        File.join(dir, "events-0.jsonl"),
        "#{JSON.generate('type' => 'hello', 'pid' => pid, 'slot' => 0)}\n"
      )

      reporter.finish

      text = output.string
      expect(text).to include("syntax error")
      expect(text).to include("without a complete report")
      expect(text).to include("0 examples, 0 failures")
    end
  end

  it "keeps reading when a pid file is still empty" do
    with_reporter do |reporter, dir, output|
      pid_path = File.join(dir, "pid-0.txt")
      File.write(pid_path, "")
      sleep 0.08
      pid = Process.spawn("true")
      Process.wait(pid)
      File.write(pid_path, pid.to_s)
      File.write(File.join(dir, "capture-0.log"), "syntax error, unexpected end-of-input\n")
      File.write(
        File.join(dir, "events-0.jsonl"),
        "#{JSON.generate('type' => 'hello', 'pid' => pid, 'slot' => 0)}\n"
      )

      reporter.finish

      text = output.string
      expect(text).to include("syntax error")
      expect(text).not_to include("progress log reader failed")
    end
  end

  it "reports a crash from a later batch that reuses the slot" do
    with_reporter do |reporter, dir, output|
      dead = Process.spawn("true")
      Process.wait(dead)
      events = [
        { "type" => "hello", "pid" => Process.pid, "slot" => 0 },
        { "type" => "start", "count" => 1, "load_time" => 0.01 },
        { "type" => "passed" },
        { "type" => "close" },
        { "type" => "exit", "status" => 0 },
        { "type" => "hello", "pid" => dead, "slot" => 0 }
      ]
      File.write(File.join(dir, "pid-0.txt"), dead.to_s)
      File.write(File.join(dir, "capture-0.log"), "second batch exploded\n")
      body = events.map { |event| JSON.generate(event) }.join("\n")
      File.write(File.join(dir, "events-0.jsonl"), "#{body}\n")

      reporter.finish

      expect(output.string).to include("second batch exploded")
    end
  end

  it "does not replay captured puts after a normal close" do
    with_reporter do |reporter, dir, output|
      events = [
        { "type" => "hello", "pid" => Process.pid, "slot" => 0 },
        { "type" => "start", "count" => 1, "load_time" => 0.01 },
        { "type" => "passed" },
        { "type" => "close" },
        { "type" => "exit", "status" => 0 }
      ]
      File.write(File.join(dir, "pid-0.txt"), Process.pid.to_s)
      File.write(File.join(dir, "capture-0.log"), "HELLO_FROM_SPEC_SHOULD_NOT_APPEAR\n")
      body = events.map { |event| JSON.generate(event) }.join("\n")
      File.write(File.join(dir, "events-0.jsonl"), "#{body}\n")

      reporter.finish

      expect(output.string).not_to include("HELLO_FROM_SPEC_SHOULD_NOT_APPEAR")
      expect(output.string).to include("1 example, 0 failures")
    end
  end
end
