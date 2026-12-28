module Potluck
  module Account; end

  struct Account::ShowEndpoint
    include Azu::Endpoint(Web::NoneRequest, HtmlPage)
    include WebPage

    get "/account"
    humans_only!

    def call : HtmlPage
      person = current_user || return sign_in_first
      own = person.instructions.try { |sealed| Vault.open(Conversations.instructions_key(person), sealed) } || ""
      page "account/show", email: person.email, instructions: own, shared: Rounds.shared(person), public_id: person.public_id!
    end
  end

  struct Account::UpdateEndpoint
    include Azu::Endpoint(Web::ProfileRequest, Azu::Response::Empty)
    include WebPage

    post "/account"
    humans_only!

    def call : Azu::Response::Empty
      person = current_user || return go("/login")
      said do
        taken = ::User.find_by(handle: profile_request.handle)
        raise Rounds::Refused.new("Someone has this name already") if taken && taken.id != person.id
        person.handle = profile_request.handle
        text = profile_request.instructions.strip
        person.instructions = text.empty? ? nil : Vault.seal(Conversations.instructions_key(person), text)
        person.save!
        notice "Saved"
      end
      go "/account"
    end
  end

  struct Account::DeleteEndpoint
    include Azu::Endpoint(Web::PasswordRequest, Azu::Response::Empty)
    include WebPage

    post "/account/delete"
    humans_only!

    def call : Azu::Response::Empty
      person = current_user || return go("/login")
      throttle_login!(person.email)
      unless authenticate(person.email, password_request.password)
        Session.session.flash["error"] = "The password is wrong"
        return go "/account"
      end
      Accounts.delete(person)
      Session.session.delete
      go "/"
    end
  end

  struct Account::SafetyEndpoint
    include Azu::Endpoint(Web::NoneRequest, HtmlPage)
    include WebPage

    get "/safety"
    public!

    def call : HtmlPage
      page "safety/index", checked: Settings.safety?
    end
  end
end
