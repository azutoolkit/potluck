module Potluck
  struct Registrations::NewEndpoint
    include Azu::Endpoint(Registrations::NewRequest, Registrations::NewPage)
    include Authentication

    get "/register"
    public!

    def call : Registrations::NewPage
      Registrations::NewPage.new(csrf_tag, flash_messages)
    end
  end
end
