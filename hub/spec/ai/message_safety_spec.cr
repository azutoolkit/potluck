require "../spec_helper"
require "azu/ai/testing"

# Nothing is asked here: the fake answers in place of the model, without a key.
describe Potluck::MessageSafety do
  before_each { ENV["SAFETY_MODEL"] = "guard" }

  after_each do
    ENV.delete("SAFETY_MODEL")
    Azu::AI.unfake
  end

  it "sorts what the safety model says" do
    {"ok" => "Ok", "self_harm" => "Help", "minors" => "Blocked", "weapons" => "Blocked"}.each do |category, result|
      model = Azu::AI.fake { |_request| {category: category}.to_json }
      Potluck::MessageSafety.new.call("Some text").to_s.should eq result
      model.requests.first.model.should eq "guard"
      model.requests.first.prompt.should contain "Some text"
    end
  end

  it "does not take an answer it does not understand for a yes" do
    Azu::AI.fake { |_request| {category: "fine, go on"}.to_json }
    Potluck::MessageSafety.new.call("Some text").unknown?.should be_true
  end

  it "does not take silence for a yes" do
    Azu::AI.fake { |_request| raise Azu::AI::Unavailable.new("down") }
    Potluck::MessageSafety.new.call("Some text").unknown?.should be_true
  end
end
