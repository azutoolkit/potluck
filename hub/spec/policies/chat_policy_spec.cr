require "../spec_helper"

describe Potluck::ChatPolicy do
  it "lets the owner read, and nobody else" do
    record = Chat.new(user_id: 1_i64, title: "title", model: "model")
    Potluck::ChatPolicy.new(Azu::Auth::Identity.new("1"), record).read?.should be_true
    Potluck::ChatPolicy.new(Azu::Auth::Identity.new("2"), record).read?.should be_false
    Potluck::ChatPolicy.new(Azu::Auth::Agent.new("1"), record).read?.should be_false
  end
end
