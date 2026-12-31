# frozen_string_literal: true

require "json"

module ParallelRspecProgress
  module Log
    module_function

    def append(path, payload)
      File.open(path, File::WRONLY | File::APPEND | File::CREAT, 0o600) do |io|
        io.flock(File::LOCK_EX)
        io.puts(dump(payload))
      end
    end

    def dump(payload)
      JSON.generate(sanitize(payload))
    end

    def sanitize(obj)
      case obj
      when String
        copy = obj.dup
        copy.force_encoding(Encoding::UTF_8)
        copy.valid_encoding? ? copy : copy.scrub
      when Hash
        obj.to_h { |key, value| [sanitize(key), sanitize(value)] }
      when Array
        obj.map { |value| sanitize(value) }
      else
        obj
      end
    end
  end
end
