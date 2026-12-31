# frozen_string_literal: true

require "rspec/core"
require "rspec/core/formatters"
require_relative "env"
require_relative "log"

module ParallelRspecProgress
  # Child-side formatter. Writes one JSON object per line and stays silent on
  # stdout, so the parent (or a coordinator process) can draw one progress view.
  class EventFormatter
    RSpec::Core::Formatters.register(
      self,
      :start,
      :example_passed,
      :example_failed,
      :example_pending,
      :message,
      :seed,
      :dump_summary,
      :close
    )

    class << self
      attr_accessor :owner

      def release!
        self.owner = nil
      end
    end

    def initialize(_output)
      Setup.after_options_parsed if defined?(Setup)

      path = ENV[LOG_ENV]
      if path.to_s.empty?
        raise ArgumentError, "#{LOG_ENV} is not set; this formatter is started by parallel_rspec_progress"
      end

      # A project that lists the formatter twice would double-count examples.
      if self.class.owner
        @io = nil
        return
      end

      @io = File.open(path, "ab")
      @io.sync = true
      self.class.owner = true
      @seed = nil
    end

    def seed(notification)
      return unless writable?
      return unless notification.seed_used?

      @seed = notification.seed
      emit("type" => "seed", "seed" => @seed)
    end

    def start(notification)
      return unless writable?

      emit(
        "type" => "start",
        "count" => notification.count,
        "load_time" => notification.load_time
      )
    end

    def example_passed(_notification)
      return unless writable?

      emit("type" => "passed")
    end

    # `message` carries both filter announcements ("Run options: ...") and
    # diagnostics for errors that are not tied to an example (`before(:suite)`,
    # a file that fails to load). The announcements are the noise this mode
    # exists to hide; the diagnostics are the only copy of those exceptions.
    def message(notification)
      return unless writable?

      text = notification.message.to_s
      return if text.strip.empty?
      return if text.lstrip.start_with?("Run options:")
      # A file that fails to load defines no examples, and RSpec then announces
      # that. The load error itself is the message worth showing.
      return if text.strip == "No examples found."

      emit(
        "type" => "message",
        "message" => text,
        "diagnostic" => diagnostic_message?(text)
      )
    end

    def example_failed(notification)
      return unless writable?

      example = notification.example
      emit(
        "type" => "failed",
        "description" => example.full_description,
        "location" => example.location_rerun_argument,
        "formatted" => notification.fully_formatted(1),
        "seed" => @seed
      )
    end

    def example_pending(notification)
      return unless writable?

      example = notification.example
      formatted = if notification.respond_to?(:fully_formatted)
                    notification.fully_formatted(1)
                  else
                    example.full_description
                  end
      emit(
        "type" => "pending",
        "description" => example.full_description,
        "location" => example.location_rerun_argument,
        "formatted" => formatted,
        "message" => example.execution_result.pending_message,
        "seed" => @seed
      )
    end

    def dump_summary(notification)
      return unless writable?

      emit(
        "type" => "summary",
        "errors_outside" => notification.errors_outside_of_examples_count,
        "duration" => notification.duration
      )
    end

    def close(_notification)
      return unless writable?

      emit("type" => "close")
    ensure
      @io&.close unless @io.nil? || @io.closed?
    end

    private

    def writable?
      @io && !@io.closed?
    end

    def diagnostic_message?(text)
      text.include?("An error occurred") || text.include?("SyntaxError") || text.include?("Failure/Error")
    end

    def emit(payload)
      io = @io
      return if io.nil? || io.closed?

      io.flock(File::LOCK_EX)
      io.puts(Log.dump(payload))
    ensure
      io&.flock(File::LOCK_UN) if io && !io.closed?
    end
  end
end
