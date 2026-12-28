module Potluck
  module Blobs; end

  struct Blobs::PutRequest
    include Azu::Request

    getter sha256 : String
    getter run : String = ""

    validate sha256, presence: true, match: /\A[0-9a-f]{64}\z/
    validate run, size: 0..60
  end

  struct Blobs::ShowRequest
    include Azu::Request

    getter sha256 : String

    validate sha256, presence: true, match: /\A[0-9a-f]{64}\z/
  end
end
