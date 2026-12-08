# frozen_string_literal: true

require "fileutils"
require "json"
require "tmpdir"
require_relative "env"
require_relative "event_formatter"
require_relative "log"
require_relative "reporter"

module ParallelRspecProgress
  # Loaded in each parallel_tests child. Redirects fd 1 and fd 2 onto a capture
  # file before any example code runs, so stock parallel_tests has nothing to
  # forward that would tear the progress bar. Events go to a JSON-lines file.
  #
  # The wrapper renders those events itself. Without the wrapper, the child
  # that takes the coordinator lock renders to the original stdout (the pipe
  # parallel_tests is already forwarding). If that child dies first, another
  # child picks up the lock at exit and prints the summary.
  module Setup
    module_function

    def install!
      return if @installed

      @installed = true
      @slot = slot_from_env
      @dir = ensure_directory
      @log_path = File.join(@dir, "events-#{@slot}.jsonl")
      @capture_path = File.join(@dir, "capture-#{@slot}.log")
      ENV[LOG_ENV] = @log_path
      ENV[SLOT_ENV] = @slot.to_s

      @saved_stdout = redirect_stdio(@capture_path)
      write_pid
      Log.append(@log_path, "type" => "hello", "pid" => Process.pid, "slot" => @slot)

      if wrapper?
        # The wrapper draws the bar. Drop the inherited pipe so this process
        # cannot write to it. parallel_tests still waits for the process.
        @saved_stdout.close
        @saved_stdout = nil
      else
        # The lock is taken now, but the reporter waits until RSpec has applied
        # --tty. That flag is parsed after --require, and the pipe parallel_tests
        # gives us is not itself a terminal.
        open_lock
        claim_lock
      end

      # A spec that forks inherits this at_exit hook. The child must not run
      # coordinator shutdown: it would wait for the parent, which is waiting
      # for the child.
      @owner_pid = Process.pid
      at_exit { on_exit }
    end

    def slot_from_env(env = ENV)
      explicit = env[SLOT_ENV]
      return Integer(explicit) if explicit && !explicit.empty?

      raw = env["TEST_ENV_NUMBER"]
      return 0 if raw.nil? || raw.strip.empty?

      # "" is process 0. Otherwise parallel_tests sets process_number + 1
      # (so the second process is "2", or "1" when --first-is-1).
      Integer(raw) - 1
    end

    def wrapper?
      ENV[WRAPPER_ENV] == "1"
    end

    def redirect_stdio(path)
      file = File.open(path, File::WRONLY | File::APPEND | File::CREAT, 0o600) # rubocop:disable Style/FileOpen -- dup the fd, then close this IO
      file.sync = true
      saved_out = $stdout.dup
      saved_out.sync = true
      $stdout.reopen(file)
      $stderr.reopen(file)
      $stdout.sync = true
      $stderr.sync = true
      file.close
      saved_out
    end

    def ensure_directory
      dir = ENV[DIR_ENV].to_s
      dir = File.join(Dir.tmpdir, "parallel-rspec-progress-#{parent_token}") if dir.empty?
      FileUtils.mkdir_p(dir)
      File.chmod(0o700, dir)
      dir
    end

    def parent_token
      pid = Process.ppid
      stat = File.read("/proc/#{pid}/stat")
      # comm is wrapped in parentheses and may contain spaces; fields after it are stable.
      tail = stat.sub(/\A\d+ \(.*\) /, "")
      start = tail.split[19]
      start ? "#{pid}-#{start}" : pid.to_s
    rescue StandardError
      Process.ppid.to_s
    end

    def write_pid
      path = File.join(@dir, "pid-#{@slot}.txt")
      temporary = "#{path}.#{Process.pid}.tmp"
      File.write(temporary, "#{Process.pid}\n")
      File.chmod(0o600, temporary)
      File.rename(temporary, path)
    end

    def open_lock
      @lock = File.open(File.join(@dir, "coordinator.lock"), File::RDWR | File::CREAT, 0o600)
    end

    def claim_lock # rubocop:disable Naming/PredicateMethod -- also records @coordinator
      return false unless @lock

      if @lock.flock(File::LOCK_EX | File::LOCK_NB)
        @coordinator = true
        true
      else
        false
      end
    end

    # Called from the formatter once RSpec has finished parsing options.
    def after_options_parsed
      return unless @installed && @coordinator && !wrapper?

      start_reporter
    rescue StandardError => e
      @saved_stdout&.puts "parallel_rspec_progress failed to start: #{e.class}: #{e.message}"
    end

    def start_reporter
      return if @reporter || @saved_stdout.nil?

      tty = terminal?
      @reporter = Reporter.start(
        directory: @dir,
        mode: coordinator_mode,
        output: @saved_stdout,
        tty: tty,
        color: tty && !ENV.key?("NO_COLOR")
      )
    end

    def terminal?
      return true if @saved_stdout.respond_to?(:tty?) && @saved_stdout.tty?
      return true if defined?(RSpec::Core) && RSpec.configuration.tty?

      false
    rescue StandardError
      false
    end

    def coordinator_mode
      ENV[MODE_ENV].to_s == "processes" ? :processes : :fuubar
    end

    def on_exit
      return unless @owner_pid == Process.pid

      status = exit_status
      begin
        Log.append(@log_path, "type" => "exit", "status" => status, "slot" => @slot)
      rescue StandardError
        nil
      end
      return if wrapper? || @saved_stdout.nil?

      begin
        if @coordinator || claim_lock
          start_reporter
          wait_for_siblings
          @reporter&.finish
        end
      rescue StandardError => e
        @saved_stdout.puts "parallel_rspec_progress coordinator failed: #{e.class}: #{e.message}"
      end
    end

    def exit_status
      error = $!
      if error.is_a?(SystemExit)
        code = error.status
        if code.is_a?(Integer)
          code
        else
          (code ? 1 : 0)
        end
      elsif error
        1
      else
        0
      end
    end

    # Slot pid files cover workers that already exited (their events are on disk).
    # PARALLEL_PID_FILE covers workers parallel_tests still has open. The short
    # grace covers a coordinator that finishes before a sibling is spawned.
    def wait_for_siblings
      deadline = monotonic + 0.5
      loop do
        pids = sibling_pids
        alive = pids.select { |pid| alive?(pid) }
        return if !pids.empty? && alive.empty?
        return if pids.empty? && !other_slots_present? && monotonic > deadline

        sleep 0.05
      end
    end

    def sibling_pids
      from_slots = Dir[File.join(@dir, "pid-*.txt")].filter_map do |path|
        slot = path[/pid-(\d+)\.txt/, 1].to_i
        next if slot == @slot

        Integer(File.read(path).strip)
      rescue ArgumentError, Errno::ENOENT
        nil
      end
      (other_pids + from_slots).uniq
    end

    def other_slots_present?
      Dir[File.join(@dir, "pid-*.txt")].any? do |path|
        path[/pid-(\d+)\.txt/, 1].to_i != @slot
      end
    end

    def other_pids
      path = ENV["PARALLEL_PID_FILE"]
      return [] if path.nil? || path.empty? || !File.exist?(path)

      contents = File.read(path)
      return [] if contents.strip.empty?

      JSON.parse(contents).map(&:to_i) - [Process.pid]
    rescue JSON::ParserError, Errno::ENOENT
      []
    end

    def alive?(pid)
      Process.kill(0, pid)
      true
    rescue Errno::ESRCH
      false
    rescue Errno::EPERM
      true
    end

    def monotonic
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end
end
