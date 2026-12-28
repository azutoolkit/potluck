require "../spec_helper"
require "azu/ai/testing"

# Nothing is asked here: the fake answers in place of the model, without a key.
describe Potluck::MessageSafety do
  after_each { Azu::AI.unfake }

  it "reads the model's answer" do
    model = Azu::AI.fake { |_request| {category: "category"}.to_json }

    answer = Potluck::MessageSafety.new.call("Some text")
    answer.category.should eq "category"
    model.requests.first.prompt.should contain "Some text"
  end

  it "refuses an answer that breaks a rule" do
    Azu::AI.fake { |_request| {category: ""}.to_json }

    expect_raises(Azu::Structured::Invalid) { Potluck::MessageSafety.new.call("Some text") }
  end
end
