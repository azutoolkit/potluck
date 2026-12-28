module Potluck
  module Mesh; end

  struct Mesh::ComputerRequest
    include Azu::Request

    @[Azu::Doc("The computer's key in the mesh")]
    getter owner : String
    @[Azu::Doc("How its node is reached, once it runs")]
    getter door : String = ""

    validate owner, presence: true, match: /\A[0-9a-f]{64}\z/
    validate door, match: /\A(eyJ[A-Za-z0-9_-]{10,8000})?\z/
  end

  struct Mesh::CenterRequest
    include Azu::Request

    getter owner : String
    getter door : String = ""
    @[Azu::Doc("Who is connected, as JSON text: a list of owner, node, models")]
    getter there : String = "[]"
    @[Azu::Doc("Whom the node lets in now, as JSON text: a list of owners")]
    getter lets_in : String = "[]"

    validate owner, presence: true, match: /\A[0-9a-f]{64}\z/
    validate door, match: /\A(eyJ[A-Za-z0-9_-]{10,8000})?\z/
    validate there, size: 2..5_000_000
    validate lets_in, size: 2..1_000_000
  end
end
