require "crinja/json"

module Potluck
  # What the pages share: who is signed in, how a page is made, and where a visitor is sent.
  module WebPage
    include SessionPrincipal

    private def page(template : String, **data) : HtmlPage
      person = current_user
      header "Cache-Control", "no-store" if person
      base = {signed_in: !person.nil?, maintainer: person.try(&.maintainer?) || false, handle: person.try(&.handle) || "",
              csrf_tag: person ? csrf_tag : "", csrf: person ? csrf_token : "", messages: flash_messages, shell: shell(person)}
      HtmlPage.new(template, JSON.parse(base.merge(data).to_json))
    end

    # What the navigation shows on every page.
    private def shell(person : ::User?)
      {live: ::TrainingRun.where(status: "running").count > 0, on: person ? Computers.training(person).size : 0,
       paused: person ? Rounds.paused?(person) : false}
    end

    private def user! : ::User
      current_user || raise Azu::Response::AuthenticationError.new
    end

    private def maintainer! : ::User
      person = user!
      raise Azu::Response::Forbidden.new unless person.maintainer?
      person
    end

    private def sign_in_first : HtmlPage
      go "/login"
      HtmlPage.none
    end

    private def go(path : String) : Azu::Response::Empty
      redirect to: path, status: 303
    end

    private def notice(text : String) : Nil
      Session.session.flash["notice"] = text
    end

    # Runs the block; what it refuses is said on the next page.
    private def said(& : ->) : Nil
      yield
    rescue ex : Rounds::Refused
      Session.session.flash["error"] = ex.title
    end
  end
end
