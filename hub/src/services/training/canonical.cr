require "json"
require "digest/sha256"

module Potluck
  # The one way to write a value of the public record, byte for byte as the trainer's `record.py` does: keys sorted, no
  # spaces, no floats. `protocol/vectors.json` holds examples both are tested with.
  module Canonical
    class Error < Exception
    end

    MAX_INT = 9007199254740991_i64 # what every JSON reader keeps exact

    def self.dump(value : JSON::Any) : String
      String.build { |io| write(io, value.raw) }
    end

    # Any value that `to_json` can write, such as a named tuple.
    def self.dump(value) : String
      dump(JSON.parse(value.to_json))
    end

    def self.sha256(text : String) : String
      Digest::SHA256.hexdigest(text)
    end

    private def self.write(io : IO, value) : Nil
      case value
      when Nil   then io << "null"
      when Bool  then io << value
      when Int64 then number(io, value)
      when Array then array(io, value)
      when Hash  then object(io, value)
      when String
        string(io, value)
      else
        raise Error.new("#{value.class} has no place in a record")
      end
    end

    private def self.number(io : IO, value : Int64) : Nil
      raise Error.new("The number is too large") if value.abs > MAX_INT
      io << value
    end

    private def self.array(io : IO, value : Array(JSON::Any)) : Nil
      io << '['
      value.each_with_index do |item, index|
        io << ',' if index > 0
        write(io, item.raw)
      end
      io << ']'
    end

    private def self.object(io : IO, value : Hash(String, JSON::Any)) : Nil
      raise Error.new("A key must be ASCII text") unless value.each_key.all?(&.ascii_only?)
      io << '{'
      value.keys.sort!.each_with_index do |key, index|
        io << ',' if index > 0
        string(io, key)
        io << ':'
        write(io, value[key].raw)
      end
      io << '}'
    end

    private def self.string(io : IO, value : String) : Nil
      raise Error.new("The text is not UTF-8") unless value.valid_encoding?
      io << '"'
      value.each_char do |char|
        case char
        when '"'  then io << "\\\""
        when '\\' then io << "\\\\"
        when '\n' then io << "\\n"
        when '\r' then io << "\\r"
        when '\t' then io << "\\t"
        when '\b' then io << "\\b"
        when '\f' then io << "\\f"
        else
          char.ord < 0x20 ? io << "\\u" << char.ord.to_s(16).rjust(4, '0') : io << char
        end
      end
      io << '"'
    end
  end
end
