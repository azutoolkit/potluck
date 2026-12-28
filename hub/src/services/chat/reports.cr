require "./vault"

module Potluck
  # Answers that people reported. Only the answer is kept, never the question, and it is encrypted like a chat.
  module Reports
    KEY = Int64::MIN # no chat's and no person's number

    def self.add(user : ::User, chat : ::Chat, answer_id : Int64, reason : String) : Nil
      answer = Conversations.lines(chat).find { |line| line.id == answer_id && !line.from_person? }
      raise Rounds::Refused.new("There is no such answer", HTTP::Status::NOT_FOUND) unless answer
      report = ::Report.new(user.id!, answer.model, reason, Vault.seal(KEY, answer.text), "open")
      report.agent_id = ::ChatMessage.find!(answer.id).agent_id
      report.save!
    end

    def self.open
      ::Report.where(state: "open").order(id: :asc).limit(50).all.map do |report|
        {id: report.id, model: report.model, reason: report.reason, computer: report.agent_id || 0_i64, answer: Vault.open(KEY, report.answer)}
      end
    end

    # The answer is not needed any more, so it goes.
    def self.close(id : Int64) : Nil
      ::Report.update_by({:id => id} of Symbol => DB::Any, {:state => "closed", :answer => ""} of Symbol => DB::Any)
    end
  end
end
