module Potluck
  # What the pages' forms and addresses hold.
  module Web; end

  struct Web::NoneRequest
    include Azu::Request
  end

  struct Web::SlugRequest
    include Azu::Request
    getter slug : String
    validate slug, presence: true, match: /\A[a-z0-9-]{1,60}\z/
  end

  struct Web::IdRequest
    include Azu::Request
    getter id : Int64
    validate id, gte: 1
  end

  # A decision, with the reason the public record gets.
  struct Web::ReasonRequest
    include Azu::Request
    getter id : Int64
    getter reason : String = ""
    getter decision : String = ""
    validate id, gte: 1
    validate reason, size: 0..500
    validate decision, size: 0..10
  end

  struct Web::FlagRequest
    include Azu::Request
    getter slug : String
    getter contribution : String = ""
    getter reason : String
    validate slug, presence: true, match: /\A[a-z0-9-]{1,60}\z/
    validate contribution, size: 0..40
    validate reason, presence: true, size: 5..500
  end

  struct Web::AskRequest
    include Azu::Request
    getter text : String
    getter model : String = "auto"
    getter chat : Int64 = 0_i64
    validate text, presence: true, size: 1..8000
    validate model, size: 1..120
  end

  struct Web::AgainRequest
    include Azu::Request
    getter id : Int64
    getter message : Int64
    getter text : String = ""
    getter model : String = "auto"
    validate text, size: 0..8000
    validate model, size: 1..120
  end

  struct Web::AnswerRequest
    include Azu::Request
    getter id : Int64
    getter answer : Int64
  end

  struct Web::TitleRequest
    include Azu::Request
    getter id : Int64
    getter title : String
    validate title, presence: true, size: 1..100
  end

  struct Web::ProfileRequest
    include Azu::Request
    getter handle : String
    getter instructions : String = ""
    validate handle, presence: true, match: /\A[\p{L}\p{N}][\p{L}\p{N} ._-]{1,28}[\p{L}\p{N}]\z/
    validate instructions, size: 0..2000
  end

  struct Web::InstructionsRequest
    include Azu::Request
    getter instructions : String = ""
    validate instructions, size: 0..2000
  end

  struct Web::PasswordRequest
    include Azu::Request
    getter password : String
    validate password, presence: true, size: 1..72, max_bytes: 72
  end

  struct Web::ReportRequest
    include Azu::Request
    getter id : Int64
    getter answer : Int64
    getter reason : String
    validate reason, presence: true, size: 3..500
  end
end
