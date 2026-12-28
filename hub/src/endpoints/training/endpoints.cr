module Potluck
  module Training; end

  # The public pages of the training. Nobody needs an account to read them.
  struct Training::IndexEndpoint
    include Azu::Endpoint(Web::NoneRequest, HtmlPage)
    include WebPage

    get "/training"
    public!

    def call : HtmlPage
      runs = ::TrainingRun.order(id: :desc).limit(100).all.map { |run| Views.run(run) }
      page "training/index", runs: runs, people: ::Contribution.where(status: "accepted").distinct.pluck(:user_id, as: Int64).uniq!.size,
        pieces: ::Contribution.where(status: "accepted").count, models: ::ReleasedModel.where(status: "released").count
    end
  end

  module Training::OneRun
    include WebPage

    private def run : ::TrainingRun
      Rounds.find(params["slug"])
    end

    private def shown(template : String) : HtmlPage
      found = run
      works = ::Contribution.where(training_run_id: found.id!)
      page template, run: Views.run(found), contributions: Views.contributions(found, current_user), chart: Views.chart(found), helpers: Views.helpers(found),
        total: works.count, computers: works.distinct.pluck(:agent_id, as: Int64).uniq!.size, decisions: Views.decisions(found), people: Views.people(found),
        record: Views.record(found), flags: Views.flags(found), job: JSON.parse(found.job), test_commitment: found.test_commitment,
        model_state: ::ReleasedModel.find_by(training_run_id: found.id!).try(&.status) || ""
    end
  end

  struct Training::ShowEndpoint
    include Azu::Endpoint(Web::SlugRequest, HtmlPage)
    include Training::OneRun

    get "/training/:slug"
    public!

    def call : HtmlPage
      shown "training/show"
    end
  end

  # The part of the page that changes, which the page asks for again while a run goes on.
  struct Training::LiveEndpoint
    include Azu::Endpoint(Web::SlugRequest, HtmlPage)
    include Training::OneRun

    get "/training/:slug/live"
    public!

    def call : HtmlPage
      shown "training/_live"
    end
  end

  # The whole record, for `potluck verify`.
  struct Training::RecordEndpoint
    include Azu::Endpoint(Web::SlugRequest, JsonAnswer)

    get "/training/:slug/record.json"
    public!
    description "The public record of a run: every entry, chained by hash."

    def call : JsonAnswer
      content_type "application/json"
      run = Rounds.find(slug_request.slug)
      JsonAnswer.build { |json| PublicRecord.to_json(json, run.slug) }
    end
  end

  # The newest entry's number and hash. Publish it anywhere else, and the record cannot be cut short unseen.
  struct Training::CheckpointEndpoint
    include Azu::Endpoint(Web::SlugRequest, JsonAnswer)

    get "/training/:slug/checkpoint.json"
    public!
    description "The number and hash of the newest entry of a run's record."

    def call : JsonAnswer
      content_type "application/json"
      run = Rounds.find(slug_request.slug)
      last = ::RecordEntry.where(chain: run.slug).order(seq: :desc).first!
      JsonAnswer.new({chain: run.slug, seq: last.seq, hash: last.entry_hash, at: last.at})
    end
  end

  struct Training::FlagEndpoint
    include Azu::Endpoint(Web::FlagRequest, Azu::Response::Empty)
    include WebPage

    post "/training/:slug/flags"
    humans_only!

    def call : Azu::Response::Empty
      person = current_user || return go("/login")
      run = Rounds.find(flag_request.slug)
      said do
        Flags.raise(person, run, flag_request.contribution, flag_request.reason.strip)
        notice "Thank you. Your concern is public now, without your name"
      end
      go "/training/#{run.slug}"
    end
  end
end
