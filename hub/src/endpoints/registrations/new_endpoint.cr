module Potluck
  struct Registrations::NewEndpoint
    include Azu::Endpoint(Registrations::NewRequest, HtmlPage)
    include WebPage

    get "/register"
    public!

    def call : HtmlPage
      page "registrations/new_page", csrf_tag: csrf_tag
    end
  end
end
