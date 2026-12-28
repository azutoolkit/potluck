module Potluck
  struct Sessions::NewEndpoint
    include Azu::Endpoint(Sessions::NewRequest, HtmlPage)
    include WebPage

    get "/login"
    public!

    def call : HtmlPage
      page "sessions/new_page", csrf_tag: csrf_tag
    end
  end
end
