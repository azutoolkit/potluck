# Written by `azu generate auth`: `azu session:setup` leaves this file alone.
require "session"

# The session lives in an encrypted cookie, so it works behind any number of processes.
class UserSession < Session::Base
  property user_id : Int64? = nil
  # The token of this session's forms. One for all its pages, so a second tab does not break the first.
  property csrf : String? = nil
  # Where the person wanted to go before signing in. Only this app writes it: see `SignInFirst`.
  property wanted : String? = nil

  def authenticated? : Bool
    !user_id.nil?
  end
end

Session.use_store(Session::CookieStore(UserSession))

Session.configure do |config|
  # SESSION_SECRET comes from the environment or the git-ignored .env. Development falls back to a random key
  # per process, which signs users out on every restart; production refuses to boot without it.
  config.secret = Azu::Env.secret("SESSION_SECRET")
  config.session_key = "potluck_session"

  # The session shard sets the cookie flags itself: Secure, HttpOnly, SameSite=Strict (browsers keep a
  # Secure cookie over plain http only on localhost). It expires with the session timeout.
  # The cookie store keeps the session in the browser: signing out clears that cookie, but a copy of
  # it stays valid until it expires. Shorten the timeout, or switch to Session::RedisStore, if you
  # need server-side revocation.
  config.timeout = 8.hours
  config.store = Session::CookieStore(UserSession).new
end

# Keeps the token of the forms in the encrypted session.
class FormTokenStore < Azu::Handler::CSRF::TokenStore
  def read(context : HTTP::Server::Context) : String?
    Session.session.current_session.csrf
  end

  def write(context : HTTP::Server::Context, token : String) : Nil
    Session.session.current_session.csrf = token
  end
end

{% if @top_level.has_constant?("Azu") && Azu.has_constant?("Dev") && Azu::Dev.has_constant?("IntegrationEvents") %}
  Azu::Dev::IntegrationEvents.sessions("cookie")
{% end %}
