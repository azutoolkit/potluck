require "../models/*"

module Potluck
  # A link that makes the person who opens it a maintainer, once. Only `maintainer invite` on the server makes one: a page for it
  # would let one maintainer make a second one of their own, and what needs two people would need only one.
  module Invites
    LIFE  = 48.hours
    REDIS = Azu::Redis.acquire

    def self.make : String
      token = Random::Secure.urlsafe_base64(32, padding: false)
      REDIS.run(&.set(key(token), "maintainer", ex: LIFE.total_seconds.to_i))
      token
    end

    def self.open?(token : String) : Bool
      !REDIS.run(&.get(key(token))).nil?
    end

    # False when the link was used before, or is too old.
    def self.accept(person : ::User, token : String) : Bool
      return false if REDIS.run(&.del(key(token))) != 1
      ::User.update_by({:id => person.id!} of Symbol => DB::Any, {:role => "maintainer"} of Symbol => DB::Any)
      true
    end

    private def self.key(token : String) : String
      "potluck:invite:#{Digest::SHA256.hexdigest(token)}"
    end
  end
end
