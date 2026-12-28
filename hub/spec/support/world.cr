require "../spec_helper"

lib LibCrypto
  fun spec_new_raw_private_key = EVP_PKEY_new_raw_private_key(type : Int32, engine : Void*, key : UInt8*, size : LibC::SizeT) : Void*
  fun spec_raw_public_key = EVP_PKEY_get_raw_public_key(key : Void*, out : UInt8*, size : LibC::SizeT*) : Int32
  fun spec_sign_init = EVP_DigestSignInit(ctx : EVP_MD_CTX, pctx : Void**, type : Void*, engine : Void*, key : Void*) : Int32
  fun spec_sign = EVP_DigestSign(ctx : EVP_MD_CTX, signature : UInt8*, size : LibC::SizeT*, data : UInt8*, length : LibC::SizeT) : Int32
end

# People, computers and runs for specs, in the test database.
module World
  TABLES = %w(answer_days repeats reports flags released_models chat_messages chats contributions shards record_entries training_runs agents users)

  class Key
    getter public : String

    def initialize
      seed = Random::Secure.random_bytes(32)
      @key = LibCrypto.spec_new_raw_private_key(LibCrypto::EVP_PKEY_ED25519, Pointer(Void).null, seed, 32)
      raw = Bytes.new(32)
      size = LibC::SizeT.new(32)
      LibCrypto.spec_raw_public_key(@key, raw, pointerof(size))
      @public = raw.hexstring
    end

    def sign(text : String) : String
      context = LibCrypto.evp_md_ctx_new
      LibCrypto.spec_sign_init(context, Pointer(Pointer(Void)).null, Pointer(Void).null, Pointer(Void).null, @key)
      signature = Bytes.new(64)
      size = LibC::SizeT.new(64)
      LibCrypto.spec_sign(context, signature, pointerof(size), text.to_slice, text.bytesize)
      LibCrypto.evp_md_ctx_free(context)
      signature.hexstring
    end
  end

  def self.clean : Nil
    raise "this is not the test database" unless Azu::Env.environment == "test"
    TABLES.each { |table| PotluckDB.exec("DELETE FROM #{table}") }
  end

  @@count = 0

  def self.user(role : String? = nil) : User
    @@count += 1
    user = User.new("person#{@@count}@example.test", Crypto::Bcrypt::Password.create("a long password", cost: 4).to_s, "Person #{@@count}", role)
    user.save!
    user
  end

  def self.computer(user : User, kind : String = "train") : {Agent, String}
    token = Azu::Auth::AgentToken.generate(AgentAccess::PREFIX)
    agent = Agent.new(user.id!, "computer", Azu::Auth::AgentToken.digest(token), Azu::Auth::AgentToken.hint(token), kind: kind)
    agent.save!
    {agent, token}
  end

  def self.file(text : String) : String
    sha = Digest::SHA256.hexdigest(text)
    Potluck::Blobs.put(sha, IO::Memory.new(text), 1_000_000_i64)
    sha
  end

  SALT = "0123456789abcdef"

  def self.job(shards : Int32 = 2, rounds : Int32 = 1) : String
    {base: {"model.safetensors" => file("base")}, data: file("data"), examples: 10, targets: ["q_proj"], shards: shards, rounds: rounds,
     rank: 4, alpha: 8, steps: 5, batch: 2, length: 32, lr_e6: 1000, seed: 1, clip_e3: 1000, account_cap_e6: 500_000}.to_json
  end

  def self.proposed(proposer : User, shards : Int32 = 2, rounds : Int32 = 1, slug : String = "first-run") : TrainingRun
    commitment = Digest::SHA256.hexdigest("#{SALT}:#{file("test")}")
    run = TrainingRun.new(slug, "First run", "Learn to answer politely", "tiny", "Apache-2.0", "hand-made", "CC0-1.0",
      job(shards, rounds), commitment, proposer.id!, "proposed", 0, rounds, shards, file("adapter 0"), 60)
    Potluck::Rounds.propose(proposer, run)
  end

  def self.running(shards : Int32 = 2, rounds : Int32 = 1) : TrainingRun
    run = proposed(user("maintainer"), shards, rounds)
    Potluck::Rounds.approve(user("maintainer"), run.id!)
    TrainingRun.find!(run.id!)
  end

  # Leases a shard and hands in *text* as its adapter.
  def self.work(run : TrainingRun, agent : Agent, key : Key, text : String) : Contribution
    lease = Potluck::Rounds.lease(agent, run.slug, key.public) || raise "no work"
    sha = file(text)
    examples = Potluck::JobSpec.from_json(run.job).examples_of(lease.shard.position)
    statement = Potluck::Signature.statement(run.slug, lease.run.round, lease.shard.position, lease.run.adapter, sha, examples)
    Potluck::Rounds.submit(agent, run.slug, lease.run.round, lease.shard.position, sha, examples, key.sign(statement))
  end

  def self.verdict(work : Contribution, reason : String = "accepted", scale : Int64 = 500_000_i64) : Potluck::Rounds::Verdict
    accepted = reason == "accepted"
    Potluck::Rounds::Verdict.new(work.public_id, accepted, reason, 123_i64, false, accepted ? scale : 0_i64)
  end
end

ENV["BLOBS_DIR"] = File.tempname("potluck-spec-blobs")
Spec.before_each { World.clean }
Spec.after_suite { FileUtils.rm_rf(ENV["BLOBS_DIR"]) }

# Time that only moves when a spec moves it.
def with_fake_clock(&)
  clock = Azu::Clock::Fake.new
  Azu::Clock.use(clock) { yield clock }
end
