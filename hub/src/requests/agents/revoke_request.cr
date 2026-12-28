module Potluck
  struct Agents::RevokeRequest
    include Azu::Request

    getter id : Int64
  end
end
