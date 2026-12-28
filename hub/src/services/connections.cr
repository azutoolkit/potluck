require "../models/*"
require "./training/rounds"

module Potluck
  # A computer that asks to be connected with somebody's account, so that nobody copies a token by hand.
  #
  # `potluck` makes the token itself and sends only its digest. It shows a code, the person opens that code here while signed in
  # and allows it, and from then on the token works. The hub never sees the token before its first real use.
  module Connections
    LIFE    = 10.minutes
    LETTERS = "BCDFGHJKLMNPQRSTVWXZ" # no vowels, so no words, and nothing that looks like something else
    CODE    = /\A[#{LETTERS}]{4}-[#{LETTERS}]{4}\z/
    REDIS   = Azu::Redis.acquire
    MOST    = 20 # computers of one person at a time

    # What a computer wants to be. One connection can ask for several kinds.
    struct Part
      include JSON::Serializable

      getter kind : String
      getter digest : String
      getter hint : String

      def initialize(@kind : String, @digest : String, @hint : String)
      end

      def sound? : Bool
        ::Agent::KINDS.includes?(kind) && digest.matches?(/\A[0-9a-f]{64}\z/) && hint.matches?(/\A[A-Za-z0-9_-]{4}\z/)
      end
    end

    struct Wanted
      include JSON::Serializable

      getter name : String
      getter parts : Array(Part)

      def initialize(@name : String, @parts : Array(Part))
      end

      # Only a maintainer's computer can do this, and it can do harm. So the code has to be typed from the terminal.
      def careful? : Bool
        parts.any? { |part| ::Agent::MAINTAINERS.includes?(part.kind) }
      end
    end

    # The code to show for this request.
    def self.ask(name : String, parts : Array(Part)) : String
      kinds = parts.map(&.kind)
      raise Rounds::Refused.new("This is not a request the hub understands", HTTP::Status::UNPROCESSABLE_ENTITY) if parts.empty? || kinds.uniq.size != kinds.size || !parts.all?(&.sound?)
      code = Array.new(8) { LETTERS[Random::Secure.rand(LETTERS.size)] }.join.insert(4, '-')
      REDIS.run do |redis|
        redis.set(key(code), Wanted.new(name, parts).to_json, ex: LIFE.total_seconds.to_i)
        redis.set(waiting(parts.first.digest), code, ex: LIFE.total_seconds.to_i)
      end
      code
    end

    def self.find(code : String) : Wanted?
      return unless code.matches?(CODE)
      REDIS.run(&.get(key(code))).try { |text| Wanted.from_json(text.to_s) }
    end

    # The person lets the computer in. A code works once.
    def self.allow(person : ::User, code : String, name : String) : Wanted
      wanted = find(code) || raise gone
      raise Rounds::Refused.new("Only a maintainer's computer can do that", HTTP::Status::FORBIDDEN) if wanted.careful? && !person.maintainer?
      raise Rounds::Refused.new("You have #{MOST} computers. Remove one you no longer use first") if Computers.of(person).size + wanted.parts.size > MOST
      take(code, wanted) || raise gone
      Potluck.atomically do
        wanted.parts.each { |part| ::Agent.new(person.id!, name, part.digest, part.hint, kind: part.kind).save! }
      end
      wanted
    end

    def self.refuse(code : String) : Nil
      find(code).try { |wanted| take(code, wanted) }
    end

    # What the computer is told while it waits. Only it knows the digest.
    def self.state(digest : String) : String
      return "connected" if ::Agent.active(digest)
      REDIS.run(&.get(waiting(digest))) ? "waiting" : "refused"
    end

    # One caller gets true, however many press the button at once. The computer stops waiting only after its record is there.
    private def self.take(code : String, wanted : Wanted) : Bool
      REDIS.run do |redis|
        next false if redis.del(key(code)) == 0
        redis.expire(waiting(wanted.parts.first.digest), 10)
        true
      end || false
    end

    private def self.gone : Rounds::Refused
      Rounds::Refused.new("This code is not known, or it is older than 10 minutes. Start the command again", HTTP::Status::NOT_FOUND)
    end

    private def self.key(code : String) : String
      "potluck:connect:#{code}"
    end

    private def self.waiting(digest : String) : String
      "potluck:connecting:#{digest}"
    end
  end
end
