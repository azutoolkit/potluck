require "../agent_tools/device"
require "../../services/training/rounds"

module Potluck
  # What a validator calls: a computer of a maintainer, with a token of the kind "judge". These are not tools for AI
  # agents, so they are not at /mcp.
  struct Judging::ProposeEndpoint
    include Azu::Endpoint(Judging::ProposeRequest, JsonAnswer)
    include AgentTools::Device

    post "/agent/judging/runs"
    description "Proposes a training run. It begins when another maintainer approves it."
    require_delegation "judge"

    def call : JsonAnswer
      content_type "application/json"
      sent = propose_request
      job = JobSpec.from_json(sent.job)
      proposer = ::User.find!(device!.user_id)
      run = ::TrainingRun.new(sent.slug, sent.title.strip, sent.goal.strip, sent.model_name, sent.model_licence, sent.data_name, sent.data_licence,
        job.to_json, sent.test_commitment, proposer.id!, "proposed", 0, job.rounds, job.shards, sent.adapter, sent.round_minutes)
      Rounds.propose(proposer, run)
      JsonAnswer.new({run: run.slug, status: run.status})
    rescue ex : JSON::ParseException
      raise Rounds::Refused.new("The job cannot be read: #{ex.message.try(&.lines.first?)}", HTTP::Status::UNPROCESSABLE_ENTITY)
    end
  end

  struct Judging::NextEndpoint
    include Azu::Endpoint(Judging::NextRequest, JsonAnswer)
    include AgentTools::Device

    post "/agent/judging/next"
    description "The round that waits for its judge, with its contributions, or nothing."
    require_delegation "judge"

    def call : JsonAnswer
      content_type "application/json"
      run = Rounds.next_round(device!.user_id, skip: next_request.skip.split(',')) || return JsonAnswer.new({waiting: false})
      works = ::Contribution.where(training_run_id: run.id!, round: run.round).order(id: :asc).all
      names = works.map(&.user_id).uniq!.to_h { |id| {id, ::User.find!(id).public_id!} }
      JsonAnswer.new({
        waiting: true, run: run.slug, state: run.round_state, round: run.round, start: run.adapter, job: JSON.parse(run.job),
        contributions: works.map_with_index { |work, seq|
          {id: work.public_id, account: names[work.user_id], shard: work.position, sha256: work.sha256, examples: work.examples,
           key: work.public_key, signature: work.signature, seq: seq}
        },
      })
    end
  end

  struct Judging::RepeatsEndpoint
    include Azu::Endpoint(Judging::RepeatsRequest, JsonAnswer)
    include AgentTools::Device

    post "/agent/judging/repeats"
    description "Asks other maintainers' judges to do work of the round again, and says what they handed in so far."
    require_delegation "judge"

    def call : JsonAnswer
      content_type "application/json"
      items = Repeats.ask(device!, repeats_request.run, repeats_request.round, repeats_request.ids.split(',', remove_empty: true))
      names = items.map(&.user_id).uniq!.reject(0).to_h { |id| {id, ::User.find!(id).public_id!} }
      JsonAnswer.new({repeats: items.map { |item| {id: item.contribution_id, sha256: item.sha256, by: names[item.user_id]? || ""} }})
    end
  end

  struct Judging::TakeRepeatEndpoint
    include Azu::Endpoint(Judging::TakeRepeatRequest, JsonAnswer)
    include AgentTools::Device

    post "/agent/judging/take_repeat"
    description "Work of another maintainer's run that this computer can do again, or nothing."
    require_delegation "judge"

    def call : JsonAnswer
      content_type "application/json"
      work = Repeats.take(device!) || return JsonAnswer.new({work: false})
      JsonAnswer.new({work: true, id: work.contribution.public_id, run: work.run.slug, round: work.run.round, shard: work.contribution.position, start: work.run.adapter})
    end
  end

  struct Judging::RepeatedEndpoint
    include Azu::Endpoint(Judging::RepeatedRequest, JsonAnswer)
    include AgentTools::Device

    post "/agent/judging/repeated"
    description "Hands in the result of work that was done again."
    require_delegation "judge"

    def call : JsonAnswer
      content_type "application/json"
      Repeats.hand_in(device!, repeated_request.id, repeated_request.sha256)
      JsonAnswer.new({ok: true})
    end
  end

  struct Judging::CloseEndpoint
    include Azu::Endpoint(Judging::CloseRequest, JsonAnswer)
    include AgentTools::Device

    post "/agent/judging/close"
    description "Records the verdicts and the merged adapter of a round, and opens the next one."
    require_delegation "judge"

    def call : JsonAnswer
      content_type "application/json"
      sent = close_request
      Rounds.close(device!.user_id, sent.run, sent.round, Array(Rounds::Verdict).from_json(sent.verdicts), sent.adapter, sent.before_e6, sent.after_e6, sent.kept)
      JsonAnswer.new({ok: true})
    rescue ex : JSON::ParseException
      raise Rounds::Refused.new("The verdicts cannot be read", HTTP::Status::UNPROCESSABLE_ENTITY)
    end
  end

  struct Judging::FinishEndpoint
    include Azu::Endpoint(Judging::FinishRequest, JsonAnswer)
    include AgentTools::Device

    post "/agent/judging/finish"
    description "Publishes the hidden test after the last round. Two maintainers then decide about the model."
    require_delegation "judge"

    def call : JsonAnswer
      content_type "application/json"
      model = Rounds.finish(device!.user_id, finish_request.run, finish_request.test, finish_request.salt, finish_request.file)
      ModelReleaseRun.start(model.id!, principal!)
      JsonAnswer.new({ok: true})
    end
  end
end
