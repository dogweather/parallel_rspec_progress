# frozen_string_literal: true

require "json"
require_relative "display"
require_relative "env"

module ParallelRspecProgress
  # Tails one JSON-lines log per child and hands events to Display.
  #
  # The wrapper creates the directory and renders here. Formatter-only mode
  # uses the same class inside the child that won the coordinator lock.
  # A slot that disappears without a formatter `close` (exit!, SIGKILL, a boot
  # crash) still contributes the tail of its captured stdout/stderr.
  class Reporter
    def self.start(**kwargs)
      reporter = new(**kwargs)
      reporter.start
      reporter
    end

    def initialize(directory:, mode:, output: $stdout, tty: nil, color: nil, processes: nil, clock: nil)
      @directory = directory
      @output = output
      @output.sync = true if @output.respond_to?(:sync=)
      @clock = clock || -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      @queue = Queue.new
      @slots = {}
      @tails = {}
      @stop = false
      @finished = false
      @error = nil
      resolved_tty = tty.nil? ? output.respond_to?(:tty?) && output.tty? : tty
      resolved_color = if color.nil?
                         resolved_tty && !ENV.key?("NO_COLOR")
                       else
                         color
                       end
      @display = Display.new(
        mode: mode,
        processes: processes,
        output: output,
        tty: resolved_tty,
        color: resolved_color,
        clock: @clock,
        started_at: @clock.call
      )
    end

    attr_reader :finished

    def start
      @renderer = Thread.new { render_loop }
      @watcher = Thread.new { watch_loop }
      self
    end

    def expect_processes(count)
      @expected_processes = count
      @queue << { "type" => "expect", "count" => count }
    end

    def leaked(text)
      return if text.nil? || text.strip.empty?

      @queue << { "type" => "message", "message" => text }
    end

    def any_slots?
      return false unless File.directory?(@directory)

      !Dir.glob(File.join(@directory, "{events,pid,capture}-*")).empty?
    end

    def finish
      return if @finished

      @finished = true
      @stop = true
      @watcher&.join
      watch_once(final: true)
      close_remaining
      # Formatter-only mode never sees parallel_tests' "N processes" line.
      # Once every slot that registered has finished, that count is the suite.
      if @expected_processes.nil? && @slots.any?
        @queue << { "type" => "expect", "count" => @slots.size }
      end
      @queue << { "type" => "suite_done" }
      @renderer&.join
      raise @error if @error
    end

    def abandon
      return if @finished

      @finished = true
      @stop = true
      @watcher&.join
      @queue << { "type" => "abandon" }
      @renderer&.join
    end

    private

    Slot = Struct.new(
      :slot,
      :pid,
      :saw_close,
      :saw_message,
      :errors_outside,
      :exit_status,
      :closed,
      :misses,
      keyword_init: true
    )

    class Tail
      def initialize(path)
        @path = path
        @pos = 0
        @buffer = String.new(encoding: Encoding::ASCII_8BIT)
      end

      def lines
        return [] unless File.exist?(@path)

        chunk = nil
        File.open(@path, "rb") do |io|
          io.seek(@pos)
          chunk = io.read
          @pos = io.pos if chunk && !chunk.empty?
        end
        return [] if chunk.nil? || chunk.empty?

        @buffer << chunk
        extract
      end

      private

      def extract
        found = []
        while (line = @buffer.slice!(/\A.*\n/))
          text = line.force_encoding(Encoding::UTF_8)
          text = text.scrub unless text.valid_encoding?
          stripped = text.strip
          found << stripped unless stripped.empty?
        end
        found
      end
    end

    def render_loop
      loop do
        event = @queue.pop
        case event["type"]
        when "suite_done"
          @display.summary
          break
        when "abandon"
          break
        when "expect"
          @display.expect_processes(event["count"])
        else
          @display.apply(event)
        end
      end
    rescue StandardError => e
      @error = e
      @output.puts
      @output.puts "progress reporter failed: #{e.class}: #{e.message}"
    end

    def watch_loop
      until @stop
        watch_once(final: false)
        break if @stop

        sleep 0.02
      end
    rescue StandardError => e
      @queue << {
        "type" => "message",
        "message" => "progress log reader failed: #{e.class}: #{e.message}",
        "diagnostic" => true
      }
    end

    def watch_once(final:)
      discover
      read_events
      check_deaths(final: final)
    end

    def discover
      return unless File.directory?(@directory)

      Dir.children(@directory).each do |name|
        case name
        when /\Aevents-(\d+)\.jsonl\z/
          slot = Integer(::Regexp.last_match(1))
          slot_state(slot)
          @tails[slot] ||= Tail.new(File.join(@directory, name))
        when /\Apid-(\d+)\.txt\z/
          slot = Integer(::Regexp.last_match(1))
          state = slot_state(slot)
          pid = parse_pid(File.read(File.join(@directory, name)))
          note_new_process(state, pid) if pid
        end
      end
    rescue Errno::ENOENT
      nil
    end

    def parse_pid(contents)
      text = contents.to_s.strip
      return if text.empty?

      Integer(text)
    rescue ArgumentError
      nil
    end

    # --test-file-limit runs another RSpec process in the same slot. The new
    # pid has to clear the previous batch's closed flag or its crash is ignored.
    def note_new_process(state, pid)
      if state.pid && state.pid != pid
        state.closed = false
        state.saw_close = false
        state.saw_message = false
        state.errors_outside = 0
        state.exit_status = nil
        state.misses = 0
      end
      state.pid = pid
    end

    def slot_state(slot)
      return @slots[slot] if @slots[slot]

      state = Slot.new(
        slot: slot,
        errors_outside: 0,
        misses: 0,
        closed: false,
        saw_close: false,
        saw_message: false
      )
      @slots[slot] = state
      @queue << { "type" => "stream_opened", "slot" => slot }
      state
    end

    def read_events
      @tails.each do |slot, tail|
        tail.lines.each { |line| handle_line(slot, line) }
      end
    end

    def handle_line(slot, line)
      event = JSON.parse(line)
    rescue JSON::ParserError
      @queue << {
        "type" => "message",
        "slot" => slot,
        "message" => "malformed progress event: #{line[0, 200]}"
      }
    else
      handle_event(slot, event)
    end

    def handle_event(slot, event)
      state = slot_state(slot)
      event["slot"] = slot
      case event["type"]
      when "hello"
        pid = parse_pid(event["pid"].to_s)
        note_new_process(state, pid) if pid
      when "exit"
        state.exit_status = event["status"]
        close_slot(state, exit_status: event["status"])
      when "close"
        state.saw_close = true
      when "message"
        state.saw_message = true if event["diagnostic"]
        @queue << event
      when "summary"
        state.errors_outside += event["errors_outside"].to_i
        @queue << event
      else
        @queue << event
      end
    end

    def check_deaths(final:)
      @slots.each_value do |state|
        next if state.closed
        next unless state.pid
        next if alive?(state.pid)

        state.misses += 1
        next if !final && state.misses < 3

        close_slot(state, exit_status: state.exit_status)
      end
    end

    def close_remaining
      @slots.each_value do |state|
        next if state.closed

        close_slot(state, exit_status: state.exit_status)
      end
    end

    def close_slot(state, exit_status:)
      return if state.closed

      state.closed = true
      @queue << {
        "type" => "stream_closed",
        "slot" => state.slot,
        "exit_status" => exit_status,
        "saw_close" => state.saw_close,
        "output" => crash_excerpt(state, exit_status)
      }
    end

    # Mirrors the parallel_tests patch: a finished formatter does not dump
    # captured example output. A process that never closed, or that counted an
    # outside-example error we never received as a message, does.
    def crash_excerpt(state, exit_status)
      return if state.saw_close && (state.errors_outside.to_i == 0 || state.saw_message)
      return if [0, 130, 143].include?(exit_status)

      output = read_capture(state.slot)
      return if output.strip.empty?

      lines = output.lines
      tail = lines.last(40)
      omitted = lines.size - tail.size
      text = tail.join
      text = "(#{omitted} lines omitted)\n#{text}" if omitted > 0
      text
    end

    def read_capture(slot)
      path = File.join(@directory, "capture-#{slot}.log")
      return "" unless File.exist?(path)

      data = File.binread(path)
      data.force_encoding(Encoding::UTF_8)
      data.valid_encoding? ? data : data.scrub
    end

    def alive?(pid)
      Process.kill(0, pid)
      true
    rescue Errno::ESRCH
      false
    rescue Errno::EPERM
      true
    end
  end
end
