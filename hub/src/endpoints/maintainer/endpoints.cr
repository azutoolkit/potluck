module Potluck
  module Maintainer; end

  # The desk of the maintainers. All they decide about a run ends up in its public record.
  struct Maintainer::IndexEndpoint
    include Azu::Endpoint(Web::NoneRequest, HtmlPage)
    include WebPage

    get "/maintainer"
    humans_only!

    def call : HtmlPage
      return sign_in_first unless current_user
      me = maintainer!
      waiting = ::ReleasedModel.where(status: ["waiting", "released"]).order(id: :desc).all
      runs = ::TrainingRun.where(status: ["proposed", "running"]).order(id: :desc).all
      page "maintainer/index",
        runs: runs.map { |run| Views.run(run).merge({mine: run.proposer_id == me.id}) },
        models: waiting.map { |model| {id: model.id, name: model.name, status: model.status, first: !model.first_by.nil?, mine: model.first_by == me.id} },
        flags: ::Flag.where(answer: "").order(id: :asc).limit(100).all.map { |flag| {id: flag.id, contribution: flag.contribution_id, reason: flag.reason} },
        steps: FirstSteps.list(hub_address), reports: Reports.open, computers: Answerers.desk, center: !Answerers.center.nil?, paused: paused
    end

    private def paused
      since = Azu::Clock.now - 7.days
      ids = ::Contribution.where(status: "rejected").where { created_at > since }.all.map(&.user_id).uniq!
      ids.map { |id| ::User.find!(id) }.select { |user| Rounds.paused?(user) }.map { |user| {id: user.id, name: Views.name(user)} }
    end
  end

  module Maintainer::Action
    include WebPage

    private def act(text : String, & : ::User ->) : Azu::Response::Empty
      return go("/login") unless current_user
      me = maintainer!
      said do
        yield me
        notice text
      end
      go "/maintainer"
    end
  end

  struct Maintainer::ApproveRunEndpoint
    include Azu::Endpoint(Web::IdRequest, Azu::Response::Empty)
    include Maintainer::Action

    post "/maintainer/runs/:id/approve"
    humans_only!

    def call : Azu::Response::Empty
      act("The run has begun") { |me| Rounds.approve(me, id_request.id) }
    end
  end

  struct Maintainer::StopRunEndpoint
    include Azu::Endpoint(Web::ReasonRequest, Azu::Response::Empty)
    include Maintainer::Action

    post "/maintainer/runs/:id/stop"
    humans_only!

    def call : Azu::Response::Empty
      act("The run was stopped") do |me|
        raise Rounds::Refused.new("Give a reason: it becomes public") if reason_request.reason.blank?
        Rounds.stop(me, reason_request.id, reason_request.reason.strip)
      end
    end
  end

  struct Maintainer::DecideModelEndpoint
    include Azu::Endpoint(Web::ReasonRequest, Azu::Response::Empty)
    include Maintainer::Action

    post "/maintainer/models/:id/decide"
    humans_only!

    def call : Azu::Response::Empty
      act("Your decision is recorded") do |me|
        model = ::ReleasedModel.find?(reason_request.id) || raise Rounds::Refused.new("There is no such model")
        case reason_request.decision
        when "approve"  then Releases.decide(me, model, true, nil)
        when "decline"  then Releases.decide(me, model, false, reason_request.reason.strip)
        when "withdraw" then Releases.withdraw(me, model, reason_request.reason.strip)
        else                 raise Rounds::Refused.new("Choose what to do")
        end
      end
    end
  end

  struct Maintainer::AnswerFlagEndpoint
    include Azu::Endpoint(Web::ReasonRequest, Azu::Response::Empty)
    include Maintainer::Action

    post "/maintainer/flags/:id/answer"
    humans_only!

    def call : Azu::Response::Empty
      act("Your answer is public now") { |me| Flags.answer(me, reason_request.id, reason_request.reason.strip) }
    end
  end

  struct Maintainer::ApproveComputerEndpoint
    include Azu::Endpoint(Web::IdRequest, Azu::Response::Empty)
    include Maintainer::Action

    post "/maintainer/computers/:id/approve"
    humans_only!

    def call : Azu::Response::Empty
      act("The computer may answer chats now") { |me| Answerers.approve(me, id_request.id) }
    end
  end

  struct Maintainer::RemoveComputerEndpoint
    include Azu::Endpoint(Web::IdRequest, Azu::Response::Empty)
    include Maintainer::Action

    post "/maintainer/computers/:id/remove"
    humans_only!

    def call : Azu::Response::Empty
      act("The computer was removed") { |_me| Answerers.remove(id_request.id) }
    end
  end

  struct Maintainer::LiftPauseEndpoint
    include Azu::Endpoint(Web::IdRequest, Azu::Response::Empty)
    include Maintainer::Action

    post "/maintainer/people/:id/lift"
    humans_only!

    def call : Azu::Response::Empty
      act("The pause is over") do |_me|
        ::User.update_by({:id => id_request.id} of Symbol => DB::Any, {:cleared_at => Azu::Clock.now} of Symbol => DB::Any)
      end
    end
  end

  struct Maintainer::CloseReportEndpoint
    include Azu::Endpoint(Web::IdRequest, Azu::Response::Empty)
    include Maintainer::Action

    post "/maintainer/reports/:id/close"
    humans_only!

    def call : Azu::Response::Empty
      act("The report is closed") { |_me| Reports.close(id_request.id) }
    end
  end
end
