module Potluck
  module Judging; end

  struct Judging::ProposeRequest
    include Azu::Request

    getter slug : String
    getter title : String
    getter goal : String
    getter model_name : String
    getter model_licence : String
    getter data_name : String
    getter data_licence : String
    @[Azu::Doc("The job as JSON text")]
    getter job : String
    getter adapter : String
    getter test_commitment : String
    getter round_minutes : Int32 = 60

    validate slug, presence: true, match: /\A[a-z0-9][a-z0-9-]{1,58}[a-z0-9]\z/
    validate title, presence: true, size: 3..120
    validate goal, presence: true, size: 10..2000
    validate model_name, presence: true, size: 1..120
    validate model_licence, presence: true, size: 1..60
    validate data_name, presence: true, size: 1..200
    validate data_licence, presence: true, size: 1..60
    validate job, presence: true, size: 2..100_000
    validate adapter, presence: true, match: /\A[0-9a-f]{64}\z/
    validate test_commitment, presence: true, match: /\A[0-9a-f]{64}\z/
    validate round_minutes, gte: 1, lte: 10_080
  end

  struct Judging::NextRequest
    include Azu::Request

    @[Azu::Doc("Runs whose hidden test is not on this judge's computer, with commas between them")]
    getter skip : String = ""

    validate skip, size: 0..10_000
  end

  struct Judging::RepeatsRequest
    include Azu::Request

    getter run : String
    getter round : Int32
    @[Azu::Doc("The contributions to do again, with commas between them. Empty only asks how far they are")]
    getter ids : String = ""

    validate run, presence: true, size: 1..60
    validate ids, size: 0..300_000
  end

  struct Judging::TakeRepeatRequest
    include Azu::Request
  end

  struct Judging::RepeatedRequest
    include Azu::Request

    @[Azu::Doc("The contribution that was done again")]
    getter id : String
    getter sha256 : String

    validate id, presence: true, size: 1..40
    validate sha256, presence: true, match: /\A[0-9a-f]{64}\z/
  end

  struct Judging::CloseRequest
    include Azu::Request

    getter run : String
    getter round : Int32
    @[Azu::Doc("The verdicts as JSON text: a list of id, accepted, reason, loss_e6, audited, scale_e6, and repeat: the file of another judge that showed it")]
    getter verdicts : String
    getter adapter : String
    getter before_e6 : Int64
    getter after_e6 : Int64
    getter kept : Bool

    validate run, presence: true, size: 1..60
    validate verdicts, presence: true, size: 2..5_000_000
    validate adapter, presence: true, match: /\A[0-9a-f]{64}\z/
  end

  struct Judging::FinishRequest
    include Azu::Request

    getter run : String
    @[Azu::Doc("SHA-256 of the hidden test, uploaded before")]
    getter test : String
    getter salt : String
    @[Azu::Doc("SHA-256 of the model as one file, uploaded before; empty when its kind has none")]
    getter file : String = ""

    validate run, presence: true, size: 1..60
    validate test, presence: true, match: /\A[0-9a-f]{64}\z/
    validate file, match: /\A([0-9a-f]{64})?\z/
    validate salt, presence: true, size: 16..128
  end
end
