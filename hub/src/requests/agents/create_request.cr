module Potluck
  struct Agents::CreateRequest
    include Azu::Request

    getter name : String
    getter kind : String = "train"

    validate name, presence: true, size: 1..60
    validate kind, in: %w(train judge)
  end
end
