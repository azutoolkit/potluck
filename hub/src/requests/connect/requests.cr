module Potluck
  module Connect; end

  struct Connect::AskRequest
    include Azu::Request

    @[Azu::Doc("What the computer is called, for its owner only")]
    getter name : String
    @[Azu::Doc("What it wants to do, as JSON text: a list of kind, digest, hint")]
    getter parts : String

    validate name, presence: true, size: 1..60
    validate parts, presence: true, size: 2..2000
  end

  struct Connect::StateRequest
    include Azu::Request
    getter digest : String
    validate digest, presence: true, match: /\A[0-9a-f]{64}\z/
  end

  struct Connect::CodeRequest
    include Azu::Request
    getter code : String = ""
    validate code, size: 0..20
  end

  struct Connect::DecideRequest
    include Azu::Request
    getter code : String
    getter typed : String = ""
    getter name : String = ""
    getter decision : String
    validate code, presence: true, size: 1..20
    validate typed, size: 0..20
    validate name, size: 0..60
    validate decision, in: %w(allow refuse)
  end

  struct Connect::InviteRequest
    include Azu::Request
    getter token : String
    validate token, presence: true, match: /\A[A-Za-z0-9_-]{43}\z/
  end
end
