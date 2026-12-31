# frozen_string_literal: true

module ParallelRspecProgress
  # Separates parallel_tests' own bookkeeping from output that leaked out of a
  # child (or from the runner itself) and records the process count printed
  # before the workers start.
  class ParentOutput
    # "process" / "processes" — `processes?` would mean "processe" plus an optional s.
    PROCESS_LINE = /\A(\d+) process(?:es)? for \d+ specs?\b/

    def initialize
      @buffer = +""
      @process_count = nil
      @in_leak = false
    end

    attr_reader :process_count

    def consume(chunk)
      text = chunk.to_s.dup
      text.force_encoding(Encoding::UTF_8)
      text = text.scrub unless text.valid_encoding?
      @buffer << text
      leaked = +""
      leaked << classify(@buffer.slice!(/\A.*\n/)) while @buffer.match?(/\A.*\n/)
      leaked
    end

    def finish
      return "" if @buffer.empty?

      tail = @buffer.dup
      @buffer.clear
      classify(tail)
    end

    private

    def classify(line)
      stripped = strip_ansi(line).strip
      if stripped.empty?
        return @in_leak ? line : ""
      end

      if (match = PROCESS_LINE.match(stripped))
        @process_count = match[1].to_i
        @in_leak = false
        return ""
      end

      if bookkeeping?(stripped)
        @in_leak = false
        return ""
      end

      @in_leak = true
      line
    end

    def bookkeeping?(stripped)
      stripped == "Using recorded test runtime" ||
        stripped.match?(/\ARuntime found for /) ||
        stripped.match?(/\ATook \d/) ||
        stripped == "Tests Failed"
    end

    def strip_ansi(text)
      text.gsub(/\e\[[\d;]*[A-Za-z]/, "")
    end
  end
end
