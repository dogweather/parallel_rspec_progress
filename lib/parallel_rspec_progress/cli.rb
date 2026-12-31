# frozen_string_literal: true

require "fileutils"
require "pty"
require "shellwords"
require "tmpdir"
require_relative "env"
require_relative "parent_output"
require_relative "reporter"

module ParallelRspecProgress
  # `parallel_rspec_progress spec -n 10`
  #
  # Spawns stock parallel_tests with this gem's formatter injected, swallows
  # the runner's own banner and per-process summary, and draws one suite view.
  # Children redirect their own stdout, so the runner never sees example output.
  class CLI
    RUNNER = "require 'parallel_tests'; ParallelTests::CLI.new.run(['--type', 'rspec', *ARGV])"
    FORMATTER = "ParallelRspecProgress::EventFormatter"

    def initialize(output: $stdout, error_output: $stderr)
      @output = output
      @error_output = error_output
      @color = nil
      @exit_early = false
      @shown = false
      @expected = false
    end

    def run(argv)
      mode, args = extract_interface!(argv)
      return 0 if @exit_early

      prepare_args!(args)
      ensure_parallel_tests!
      dir = Dir.mktmpdir("parallel-rspec-progress-")
      File.chmod(0o700, dir)
      reporter = Reporter.start(
        directory: dir,
        mode: mode,
        output: @output,
        color: color_flag
      )
      run_parallel(dir, args, reporter)
    rescue Error => e
      @error_output.puts e.message
      1
    ensure
      reporter&.abandon unless reporter.nil? || reporter.finished
      FileUtils.remove_entry(dir) if dir && File.directory?(dir)
    end

    # Used by unit tests. Does not spawn parallel_tests.
    def plan(argv)
      mode, args = extract_interface!(argv)
      prepare_args!(args) unless @exit_early
      { mode: mode, args: args, exit_early: @exit_early }
    end

    private

    def extract_interface!(argv)
      args = argv.map(&:dup)
      dash = args.index("--")
      head = dash ? args[0...dash] : args
      tail = dash ? args[dash..] : []
      mode = :fuubar
      cleaned = []
      index = 0
      while index < head.length
        case head[index]
        when "-h", "--help"
          @output.puts help_text
          @exit_early = true
          return [:fuubar, []]
        when "-v", "--version"
          @output.puts VERSION
          @exit_early = true
          return [:fuubar, []]
        when "--processes"
          mode = :processes
        when "--no-color"
          @color = false
        when "--mode"
          value = head[index + 1]
          raise Error, "--mode needs fuubar or processes" if value.nil? || value.start_with?("-")

          mode = parse_mode(value)
          index += 1
        when /\A--mode=(.+)\z/
          mode = parse_mode(::Regexp.last_match(1))
        else
          cleaned << head[index]
        end
        index += 1
      end
      [mode, cleaned + tail]
    end

    def parse_mode(value)
      unless %w[fuubar processes].include?(value)
        raise Error, "Unsupported mode #{value.inspect} (use fuubar or processes)"
      end

      value.to_sym
    end

    def prepare_args!(args)
      if args.include?("--serialize-stdout")
        raise Error, "--serialize-stdout cannot be combined with parallel_rspec_progress"
      end

      # --quiet hides the "N processes for M specs" line, which is how we learn
      # the denominator. Drop it and filter that line (and Took / Tests Failed)
      # ourselves. Leave it in place when --verbose is also set so parallel_tests
      # still reports that those two flags conflict.
      args.delete("--quiet") if args.include?("--quiet") && !args.include?("--verbose")
      inject_formatter!(args)
      args
    end

    # `-o` is one string that parallel_tests shell-splits into rspec arguments.
    # Everything after the last `--` is a spec file, so a single `-- spec`
    # must keep `-o` in front of that delimiter. Two `--` markers mean
    # `-- <rspec args> -- <files>`; those tokens go after the first.
    def inject_formatter!(args)
      tokens = ["-r", hook_path, "--format", FORMATTER]
      tokens += ["--color", "--tty"] if pass_tty_color?(args)

      if args.count("--") >= 2
        args.insert(args.index("--") + 1, *tokens)
        return
      end

      flag_index = args.index { |arg| ["-o", "--test-options"].include?(arg) }
      if flag_index
        raise Error, "#{args[flag_index]} needs a value" if args[flag_index + 1].nil?

        args[flag_index + 1] = "#{Shellwords.join(tokens)} #{args[flag_index + 1]}".strip
        return
      end

      equals = args.index { |arg| arg.start_with?("--test-options=") }
      if equals
        flag, value = args[equals].split("=", 2)
        args[equals] = "#{flag}=#{Shellwords.join(tokens)} #{value}".strip
        return
      end

      injected = ["-o", Shellwords.join(tokens)]
      if (dash = args.index("--"))
        args.insert(dash, *injected)
      else
        args.concat(injected)
      end
    end

    def pass_tty_color?(args)
      return false if @color == false
      return false if ENV.key?("NO_COLOR")
      return false unless @output.respond_to?(:tty?) && @output.tty?

      flat = args.join(" ")
      return false if flat.match?(/--(?:no-)?color\b/) || flat.include?("--mono")
      return false if flat.include?("--tty") || flat.include?("--no-tty")

      true
    end

    def color_flag
      return false if @color == false
      return false if ENV.key?("NO_COLOR")

      nil
    end

    def hook_path
      File.expand_path("child_hook.rb", __dir__)
    end

    def ensure_parallel_tests!
      require "parallel_tests"
    rescue LoadError
      raise Error, "parallel_tests could not be loaded. Add it to the Gemfile and run with bundle exec."
    end

    def run_parallel(dir, args, reporter)
      parent = ParentOutput.new
      raw = +""
      status = read_runner(dir, args) do |chunk|
        raw << chunk
        publish_leak(reporter, parent.consume(chunk))
        next unless parent.process_count && !@expected

        reporter.expect_processes(parent.process_count)
        @expected = true
      end
      publish_leak(reporter, parent.finish)
      if parent.process_count && !@expected
        reporter.expect_processes(parent.process_count)
        @expected = true
      end

      if reporter.any_slots?
        reporter.finish
      else
        reporter.abandon
        @output.print(raw) unless @shown
      end
      status_code(status)
    end

    # A pipe makes parallel_tests fully buffer its banner until exit, so the
    # live total never appears. A pty flushes that line as soon as it is printed.
    def read_runner(dir, args, &)
      command = [Gem.ruby, "-e", RUNNER, "--", *args]
      read_runner_on_pty(dir, command, &)
    rescue NotImplementedError
      read_runner_on_pipe(dir, command, &)
    end

    def read_runner_on_pty(dir, command)
      status = nil
      PTY.open do |master, slave|
        pid = Process.spawn(child_env(dir), *command, in: slave, out: slave, err: slave)
        slave.close
        begin
          loop { yield master.readpartial(8192) }
        rescue EOFError, Errno::EIO
          nil
        ensure
          _, status = Process.wait2(pid)
        end
      end
      status
    end

    def read_runner_on_pipe(dir, command)
      IO.popen(child_env(dir), command, err: %i[child out]) do |io|
        loop { yield io.readpartial(8192) }
      rescue EOFError
        nil
      end
      $?
    end

    def publish_leak(reporter, leaked)
      return if leaked.nil? || leaked.strip.empty?

      @shown = true
      if @expected || reporter.any_slots?
        reporter.leaked(leaked)
      else
        @output.print(leaked)
      end
    end

    def child_env(dir)
      env = ENV.to_h.merge(
        DIR_ENV => dir,
        WRAPPER_ENV => "1"
      )
      extra = rubylib_for_child
      if extra && !extra.empty?
        env["RUBYLIB"] = [extra, env["RUBYLIB"]].compact.reject(&:empty?).join(File::PATH_SEPARATOR)
      end
      env
    end

    # Under `bundle exec`, RUBYOPT already activates the bundle in the child.
    # Outside Bundler, the child ruby process does not inherit activated gems.
    def rubylib_for_child
      return if ENV["BUNDLE_GEMFILE"] || ENV["RUBYOPT"].to_s.include?("bundler/setup")

      $LOAD_PATH.select { |path| File.directory?(File.join(path.to_s, "parallel_tests")) }.join(File::PATH_SEPARATOR)
    end

    def status_code(status)
      return 1 unless status

      if status.exitstatus
        status.exitstatus
      elsif status.termsig
        status.termsig + 128
      else
        1
      end
    end

    def help_text
      <<~TEXT
        Usage: parallel_rspec_progress [options] [parallel_rspec arguments]

        One progress view for a whole parallel_rspec run, using the released
        parallel_tests gem. Example output stays off the bar. A child that
        crashes still prints the tail of its output.

          parallel_rspec_progress spec -n 10
          parallel_rspec_progress --mode processes spec -n 10

        Options:
          --mode MODE     fuubar (default) or processes
          --processes     same as --mode processes
          --no-color      disable color
          -h, --help      show this help
          -v, --version   show parallel_rspec_progress version

        Other arguments are passed to parallel_rspec. --serialize-stdout is
        rejected. --quiet is unnecessary; the runner's own banner and summary
        are not shown. For runner help: parallel_rspec --help

        Formatter-only (no wrapper), in .rspec_parallel:

          --require parallel_rspec_progress/child_hook
          --format ParallelRspecProgress::EventFormatter

        Then: bundle exec parallel_rspec spec -n 10 --quiet
        Use PARALLEL_RSPEC_PROGRESS_MODE=processes for one line per process.
      TEXT
    end
  end
end
