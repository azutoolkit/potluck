require "./canonical"

module Potluck
  # The public record of a training run: entries chained by hash. There is no way here to change or remove one.
  module PublicRecord
    START = "0" * 64

    # Adds an entry. Call it inside a transaction that holds the run's lock, so that no two take the same place; the
    # unique index on (chain, seq) refuses it otherwise.
    def self.append(chain : String, kind : String, body) : ::RecordEntry
      last = ::RecordEntry.where(chain: chain).order(seq: :desc).first
      seq = (last.try(&.seq) || 0) + 1
      prev = last.try(&.entry_hash) || START
      at = Azu::Clock.now.to_utc.to_s("%Y-%m-%dT%H:%M:%SZ")
      text = Canonical.dump(body)
      hash = digest(chain, seq, prev, kind, at, text)
      entry = ::RecordEntry.new(chain, seq, prev, kind, at, text, hash)
      entry.save!
      entry
    end

    def self.digest(chain : String, seq : Int32, prev : String, kind : String, at : String, body : String) : String
      Canonical.sha256(Canonical.dump({chain: chain, seq: seq, prev: prev, kind: kind, at: at, body: JSON.parse(body)}))
    end

    def self.entries(chain : String) : Array(::RecordEntry)
      ::RecordEntry.where(chain: chain).order(seq: :asc).all
    end

    # The first entry that is not what it was when it was written, or nil when all are.
    def self.broken(chain : String) : Int32?
      prev = START
      entries(chain).each_with_index(1) do |entry, number|
        whole = entry.seq == number && entry.prev == prev &&
                entry.entry_hash == digest(entry.chain, entry.seq, entry.prev, entry.kind, entry.at, entry.body)
        return number unless whole
        prev = entry.entry_hash
      end
    end

    # The record as `potluck verify` reads it.
    def self.to_json(json : JSON::Builder, chain : String) : Nil
      json.object do
        json.field "chain", chain
        json.field "entries" do
          json.array do
            entries(chain).each do |entry|
              json.object do
                json.field "chain", entry.chain
                json.field "seq", entry.seq
                json.field "prev", entry.prev
                json.field "kind", entry.kind
                json.field "at", entry.at
                json.field("body") { json.raw entry.body }
                json.field "hash", entry.entry_hash
              end
            end
          end
        end
      end
    end
  end
end
