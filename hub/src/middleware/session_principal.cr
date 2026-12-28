module Potluck
  # Makes the signed-in user the principal of an endpoint, so that `authorize` and `allowed?` can ask a policy
  # about them. Include it after `Azu::Endpoint`:
  #
  #   include Azu::Endpoint(...)
  #   include SessionPrincipal
  #
  # The principal's id is the user's id as text, and a maintainer has the role `maintainer`.
  module SessionPrincipal
    include Authentication

    private def principal? : Azu::Auth::Principal?
      current_user.try(&.principal)
    end

    private def principal! : Azu::Auth::Principal
      principal? || raise Azu::Response::AuthenticationError.new
    end
  end
end
