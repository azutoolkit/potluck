require "../support/world"

VECTORS = JSON.parse(File.read("#{__DIR__}/../../../protocol/vectors.json"))

# The same examples the trainer's tests read: both languages must write the same bytes.
describe Potluck::Canonical do
  it "writes every example of the protocol as the trainer does" do
    VECTORS["canonical"].as_a.each { |example| Potluck::Canonical.dump(example["value"]).should eq(example["text"].as_s) }
  end

  it "refuses numbers with a fraction and numbers that readers round" do
    expect_raises(Potluck::Canonical::Error) { Potluck::Canonical.dump(JSON.parse("[1.5]")) }
    expect_raises(Potluck::Canonical::Error) { Potluck::Canonical.dump(JSON.parse("[9007199254740992]")) }
  end
end

describe Potluck::Signature do
  it "accepts the protocol's signature and no changed one" do
    example = VECTORS["signature"]
    key, signature, statement = example["key"].as_s, example["signature"].as_s, example["statement"]
    text = Potluck::Canonical.dump(statement)
    Potluck::Signature.valid?(key, signature, text).should be_true
    Potluck::Signature.valid?(key, signature, text + " ").should be_false
    Potluck::Signature.valid?(key, signature.sub(signature[0], signature[0] == '0' ? '1' : '0'), text).should be_false
    Potluck::Signature.valid?("00" * 32, signature, text).should be_false
    Potluck::Signature.valid?("no hex", signature, text).should be_false
    Potluck::Signature.valid?(key, "", text).should be_false
  end
end

describe Potluck::PublicRecord do
  it "gives each entry of the protocol its hash" do
    VECTORS["entries"].as_a.each do |entry|
      Potluck::PublicRecord.digest(entry["chain"].as_s, entry["seq"].as_i, entry["prev"].as_s, entry["kind"].as_s, entry["at"].as_s, entry["body"].to_json)
        .should eq(entry["hash"].as_s)
    end
  end

  it "chains entries and shows where one was changed" do
    3.times { |number| Potluck::PublicRecord.append("c", "note", {number: number}) }
    Potluck::PublicRecord.entries("c").map(&.seq).should eq([1, 2, 3])
    Potluck::PublicRecord.broken("c").should be_nil
    PotluckDB.exec("UPDATE record_entries SET body = '{\"number\":9}' WHERE chain = 'c' AND seq = 2")
    Potluck::PublicRecord.broken("c").should eq(2)
  end

  it "cannot hold two entries at one place" do
    entry = Potluck::PublicRecord.append("c", "note", {n: 1})
    again = RecordEntry.new("c", 1, entry.prev, "note", entry.at, entry.body, entry.entry_hash)
    expect_raises(Exception) { again.save! }
  end
end
