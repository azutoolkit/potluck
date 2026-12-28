module Potluck
  # A small JSON answer for the programs that talk to the hub.
  struct JsonAnswer
    include Azu::Response

    def initialize(value)
      @text = value.to_json
    end

    def self.build(& : JSON::Builder ->) : JsonAnswer
      raw(JSON.build { |json| yield json })
    end

    def self.raw(text : String) : JsonAnswer
      answer = allocate
      answer.text = text
      answer
    end

    protected setter text : String = ""

    def render
      @text
    end
  end
end
