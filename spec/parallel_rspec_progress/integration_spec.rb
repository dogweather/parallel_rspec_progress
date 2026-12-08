# frozen_string_literal: true

require "spec_helper"
require "fileutils"
require "open3"
require "pty"
require "shellwords"
require "timeout"

RSpec.describe "parallel_rspec_progress end to end" do
  def demo_dir
    File.expand_path("../../demo", __dir__)
  end

  def progress_exe
    File.expand_path("../../exe/parallel_rspec_progress", __dir__)
  end

  def run_progress(args, chdir:, pty:)
    home = Dir.mktmpdir("progress-home-")
    env = ENV.to_h.merge("HOME" => home)
    # spawn merges this hash into the parent environment. nil unsets a variable.
    env["NO_COLOR"] = nil
    %w[
      PARALLEL_RSPEC_PROGRESS_DIR
      PARALLEL_RSPEC_PROGRESS_WRAPPER
      PARALLEL_RSPEC_PROGRESS_LOG
      PARALLEL_RSPEC_PROGRESS_MODE
    ].each { |key| env[key] = nil }
    cmd = [Gem.ruby, progress_exe, *args]
    output = +""
    code = nil
    begin
      if pty
        output, code = pty_run(env, cmd, chdir)
      else
        output, code = pipe_run(env, cmd, chdir)
      end
    ensure
      FileUtils.remove_entry(home) if home && File.directory?(home)
    end
    [output, code]
  end

  def pipe_run(env, cmd, chdir)
    output = +""
    status = nil
    read, write = IO.pipe
    pid = Process.spawn(env, *cmd, chdir: chdir, out: write, err: write, pgroup: true)
    write.close
    begin
      Timeout.timeout(180) { output = read.read }
      _, status = Process.wait2(pid)
    rescue Timeout::Error
      begin
        Process.kill("KILL", -pid)
      rescue StandardError
        nil
      end
      begin
        Process.wait2(pid)
      rescue StandardError
        nil
      end
      raise "timed out: #{cmd.join(' ')}"
    ensure
      read.close unless read.closed?
    end
    [output, status_code(status)]
  end

  def pty_run(env, cmd, chdir)
    output = +""
    code = nil
    PTY.open do |master, slave|
      slave.winsize = [40, 100] if slave.respond_to?(:winsize=)
      pid = Process.spawn(env, *cmd, chdir: chdir, in: slave, out: slave, err: slave, pgroup: true)
      slave.close
      begin
        Timeout.timeout(180) do
          loop { output << master.readpartial(8192) }
        end
      rescue EOFError, Errno::EIO
        nil
      rescue Timeout::Error
        begin
          Process.kill("KILL", -pid)
        rescue StandardError
          nil
        end
        raise "timed out: #{cmd.join(' ')}"
      end
      _, status = Process.wait2(pid)
      code = status_code(status)
    end
    [output, code]
  end

  def status_code(status)
    if status.exitstatus
      status.exitstatus
    elsif status.termsig
      status.termsig + 128
    else
      1
    end
  end

  def utf8(text)
    copy = text.to_s.dup
    copy.force_encoding(Encoding::UTF_8)
    copy.valid_encoding? ? copy : copy.scrub
  end

  def plain(text)
    strip_ansi(utf8(text)).gsub("\r", "")
  end

  it "draws one bar for 10 processes and hides example noise" do
    output, code = run_progress(["spec", "-n", "10"], chdir: demo_dir, pty: true)
    output = utf8(output)
    text = plain(output)

    expect(code).not_to eq(0)
    expect(output).to include("Progress:")
    expect(output).to include("█")
    expect(output).to include("\e[31m")
    expect(text).to include("rejects a bad password")
    expect(text).to include("totals the line items")
    expect(text).to include("not yet")
    expect(text).to include("suite blew up")
    expect(text).to include("spec file failed to load")
    expect(text).to include("worker exploded")
    expect(text).to include("without a complete report")
    expect(text).to include("outside of examples")
    expect(text).not_to include("HELLO_FROM_SPEC_SHOULD_NOT_APPEAR")
    expect(text).not_to include("WARN_FROM_SPEC_SHOULD_NOT_APPEAR")
    expect(text).not_to include("Run options:")
    expect(text).not_to include("processes for")
    expect(text).not_to include("Took ")
    expect(text).not_to include("Tests Failed")
    expect(text.scan("Finished in").size).to eq(1)
    expect(text).to match(/rspec .*fail_login_spec\.rb:\d+ --seed \d+ # login rejects a bad password/)
    expect(text).to match(/rspec .*fail_invoice_spec\.rb:\d+ --seed \d+ # invoice totals the line items/)
  end

  it "prints a dot stream when stdout is not a terminal" do
    output, code = run_progress(["spec", "-n", "10"], chdir: demo_dir, pty: false)
    output = utf8(output)
    text = plain(output)

    expect(code).not_to eq(0)
    expect(text).not_to include("Progress:")
    expect(text).not_to include("█")
    expect(text).to include(".")
    expect(text).to include("rejects a bad password")
    expect(text).to include("worker exploded")
    expect(text).not_to include("HELLO_FROM_SPEC_SHOULD_NOT_APPEAR")
    expect(text.scan("Finished in").size).to eq(1)
  end

  it "draws one line per process in processes mode" do
    output, = run_progress(["--processes", "spec", "-n", "10"], chdir: demo_dir, pty: true)
    output = utf8(output)
    text = plain(output)

    expect(output).to include("[ 1]")
    expect(text).to include("Processes:")
    expect(text).to include("exited before loading examples").or include("loading examples")
    expect(text).not_to include("HELLO_FROM_SPEC_SHOULD_NOT_APPEAR")
    expect(text).to include("worker exploded")
    expect(text.scan("Finished in").size).to eq(1)
  end

  it "works as a formatter configured through parallel_rspec, without the wrapper" do
    hook = File.expand_path("../../lib/parallel_rspec_progress/child_hook.rb", __dir__)
    injected = Shellwords.join(
      ["-r", hook, "--format", "ParallelRspecProgress::EventFormatter", "--order", "random"]
    )
    home = Dir.mktmpdir("progress-home-")
    env = ENV.to_h.merge("HOME" => home)
    env["NO_COLOR"] = nil
    code = "require 'parallel_tests'; ParallelTests::CLI.new.run(['--type', 'rspec', *ARGV])"
    cmd = [
      Gem.ruby, "-e", code, "--",
      "spec", "-n", "10", "--quiet",
      "-o", injected
    ]
    output, status = nil
    Dir.chdir(demo_dir) do
      output, status = pty_run(env, cmd, demo_dir)
    end
    output = utf8(output)
    text = plain(output)

    expect(status).not_to eq(0)
    expect(output).to include("Progress:")
    expect(text).to include("rejects a bad password")
    expect(text).to include("suite blew up")
    expect(text).to include("worker exploded")
    expect(text).not_to include("HELLO_FROM_SPEC_SHOULD_NOT_APPEAR")
    expect(text).not_to include("Run options:")
    expect(text.scan("Finished in").size).to eq(1)
  ensure
    FileUtils.remove_entry(home) if home && File.directory?(home)
  end

  it "learns the suite total while an example is still running" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "spec"))
      File.write(
        File.join(dir, "spec", "slow_spec.rb"),
        "RSpec.describe('slow') { it('waits') { sleep 0.8; expect(1).to eq(1) } }\n"
      )
      home = Dir.mktmpdir("progress-home-")
      env = ENV.to_h.merge("HOME" => home)
      env["NO_COLOR"] = nil
      output = +""
      saw_total = false
      pid = nil
      PTY.open do |master, slave|
        pid = Process.spawn(
          env,
          Gem.ruby, progress_exe, "spec", "-n", "1",
          chdir: dir, in: slave, out: slave, err: slave, pgroup: true
        )
        slave.close
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 8
        begin
          while Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
            next unless master.wait_readable(0.1)

            output << master.readpartial(4096)
            text = plain(output)
            if text.match?(%r{\(\d+/[1-9]\d*\)}) && !text.include?("Finished in")
              saw_total = true
              break
            end
          end
        rescue EOFError, Errno::EIO
          nil
        ensure
          begin
            Process.kill("TERM", -pid) if pid
          rescue Errno::ESRCH, Errno::EPERM
            nil
          end
          Process.wait2(pid) if pid
        end
      end
      expect(saw_total).to eq(true), plain(output)
    ensure
      FileUtils.remove_entry(home) if home && File.directory?(home)
    end
  end

  it "exits 0 for a passing suite and shells-escapes a failing path" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "spec", "odd name"))
      File.write(File.join(dir, ".rspec"), "--order random\n")
      File.write(
        File.join(dir, "spec", "ok_spec.rb"),
        "RSpec.describe('ok') { it('works') { expect(1).to eq(1) } }\n"
      )
      pass_out, pass_code = run_progress(["spec/ok_spec.rb", "-n", "1"], chdir: dir, pty: false)
      expect(pass_code).to eq(0)
      expect(plain(pass_out)).to include("1 example, 0 failures")
      expect(plain(pass_out)).not_to include("Run options:")

      dash_out, dash_code = run_progress(["-n", "1", "--", "spec/ok_spec.rb"], chdir: dir, pty: false)
      expect(dash_code).to eq(0)
      expect(plain(dash_out)).to include("1 example, 0 failures")
      expect(plain(dash_out)).not_to include("No such file")

      File.write(
        File.join(dir, "spec", "odd name", "fail_spec.rb"),
        "RSpec.describe('gaps') { it('breaks') { expect(1).to eq(2) } }\n"
      )
      fail_out, fail_code = run_progress(["spec", "-n", "2"], chdir: dir, pty: false)
      text = plain(fail_out)
      expect(fail_code).not_to eq(0)
      expect(text).to match(%r{rspec .*odd\\ name/fail_spec\.rb:\d+ --seed \d+ # gaps breaks})
    end
  end
end
