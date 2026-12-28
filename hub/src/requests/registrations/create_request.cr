module Potluck
  struct Registrations::CreateRequest
    include Azu::Request

    getter email : String
    getter password : String
    @[Azu::Doc("The public name")]
    getter handle : String
    @[Azu::Doc("yes, from someone who is old enough")]
    getter old_enough : String = ""

    validate email, presence: true, size: 3..254, match: /\A[^@\s]+@[^@\s]+\z/
    validate password, presence: true, size: 8..72, max_bytes: 72
    validate handle, presence: true, match: /\A[\p{L}\p{N}][\p{L}\p{N} ._-]{1,28}[\p{L}\p{N}]\z/
    validate old_enough, in: %w(yes), message: "You must be 18 or older to use Potluck"
  end
end
