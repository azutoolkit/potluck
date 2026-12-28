module Potluck
  # A training job as the trainer's `job.py` reads it: data, never code. Unknown fields are refused.
  @[JSON::Serializable::Options(emit_nulls: false)]
  struct JobSpec
    include JSON::Serializable
    include JSON::Serializable::Strict

    getter base : Hash(String, String)
    getter data : String
    getter examples : Int32
    getter targets : Array(String)
    getter shards : Int32
    getter rounds : Int32
    getter rank : Int32
    getter alpha : Int32
    getter steps : Int32
    getter batch : Int32
    getter length : Int32
    getter lr_e6 : Int32
    getter seed : Int32
    getter clip_e3 : Int32
    getter account_cap_e6 : Int32

    # Files a base model may consist of. No Python, no pickle.
    MODEL_FILES = /\A[A-Za-z0-9][A-Za-z0-9._-]{0,120}\.(safetensors|json|txt|model|jinja)\z/

    def problem : String?
      return "base names a file that is not allowed" unless !base.empty? && base.all? { |name, sha| name.matches?(MODEL_FILES) && sha.matches?(Blobs::HEX) }
      return "data must be a SHA-256" unless data.matches?(Blobs::HEX)
      return "targets must name layers" unless targets.size.in?(1..32) && targets.all?(&.matches?(/\A[A-Za-z0-9_]{1,64}\z/))
      limits.each { |name, value, range| return "#{name} must be from #{range.begin} to #{range.end}" unless range.includes?(value) }
      "there are more shards than examples" if shards > examples
    end

    private def limits
      {
        {"examples", examples, 1..50_000_000}, {"shards", shards, 1..10_000}, {"rounds", rounds, 1..10_000},
        {"rank", rank, 1..256}, {"alpha", alpha, 1..1024}, {"steps", steps, 1..100_000}, {"batch", batch, 1..1024},
        {"length", length, 8..32_768}, {"lr_e6", lr_e6, 1..1_000_000}, {"seed", seed, 0..Int32::MAX},
        {"clip_e3", clip_e3, 1..1_000_000}, {"account_cap_e6", account_cap_e6, 1..1_000_000},
      }
    end

    # Every file the job needs.
    def files : Array(String)
      base.values << data
    end

    # How many examples a shard has.
    def examples_of(shard : Int32) : Int32
      (examples - shard + shards - 1) // shards
    end
  end
end
