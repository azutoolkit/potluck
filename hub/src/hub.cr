# Load .env, .env.<CRYSTAL_ENV> and .env.local from the working directory before azu is required: Azu::CONFIG
# reads PORT, HOST and CRYSTAL_ENV when it is created. A variable already in the process environment always
# wins, so a container that injects real values is unaffected. See docs/reference/configuration/env.md in azu.
require "azu/env"
Azu::Env.load_all
require "azu"
# The development dashboard and performance monitor live behind azu/dev (needs azu >= 0.5.118).
require "azu/dev"
require "./initializers/**"
# Only the schema: src/db/seed.cr would run on every boot, and `azu db:migrate` requires the migrations itself.
require "./db/schema"

# Azu Framework Application
# Docs: https://azutoolkit.org
module Potluck
  include Azu
  VERSION = "0.1.0"

  configure do |c|
    # Web Application Configuration
    # Uncomment to enable Spark real time apps
    # Docs: https://azutoolkit.org/spark
    # c.router.ws "/live-view", Spark
    c.templates.path = "./public/templates"

    # Every route needs a signed-in person or an agent, unless it says `public!`; and an agent gets only where the route
    # invites agents (`require_delegation`). A route that says nothing is closed.
    c.auth.enabled = true
    c.auth.agents = :opt_in
    c.auth.authenticate { |_context| SignedIn.principal.as(Azu::Auth::Principal?) }
  end

  Azu::Handler::CSRF.configure do |csrf|
    csrf.strategy = Azu::Handler::CSRF::Strategy::SynchronizerToken
    csrf.token_store = FormTokenStore.new
    # CSRF_SECRET comes from the environment or the git-ignored .env. Development falls back to a random key per
    # process (forms break behind several processes); production refuses to boot without it.
    csrf.secret_key = Azu::Env.secret("CSRF_SECRET")
  end

  # Scripts, styles and requests only from here, and no picture from elsewhere: whatever a model writes, the page
  # loads nothing for it and tells nobody that it was read.
  CSP = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; font-src 'self'; connect-src 'self'; " \
        "form-action 'self'; base-uri 'none'; frame-ancestors 'none'"

  # A typed array: handing Azu an array of a union of handler classes as Array(HTTP::Handler) corrupts it
  # in optimized builds (IndexError / SIGSEGV at boot).
  def self.handlers : Array(HTTP::Handler)
    [
      # AI agents, by their token. First, so that CSRF knows them: they have no cookie and no form token.
      AgentAccess.gate,
      Azu::Handler::RequestId.new,
      Session::SessionHandler(UserSession).new(Session.session),
      Azu::Handler::CSRF.default, # reads the session's token, so it comes after the session
      *dev_handlers,
      # Logger outside Rescuer, as azu's default_handlers: it logs the status the Rescuer set (a 404, not a 200).
      Azu::Handler::Logger.new,
      Azu::Handler::Rescuer.new,
      # HSTS only when this app terminates TLS itself (Azu::CONFIG.tls?); a TLS-terminating proxy must add it.
      Azu::Handler::SecurityHeaders.new(hsts: Azu::CONFIG.tls?, frame_options: "DENY", content_security_policy: CSP),
      # Static files from public/: a missing file falls through to the router, so azu's own 404 answers it
      # (a handler used as a route has no next handler and would answer with a bare text/plain 404).
      # except: never serves /templates from public/ (the Jinja sources), whatever the case, encoding or dot segments
      # of the path; routes of your own under /templates still work, the router answers them.
      Azu::Handler::Static.new(except: ["/templates"]),
      # After the session (it reads the cookie's person) and before anything that answers.
      SignInFirst.new,
      Azu::Handler::Authentication.new(Azu::CONFIG),
      AgentAccess.mcp,
    ] of HTTP::Handler
  end

  # Development tooling (query dashboard, performance monitor); decided when the app boots, so a
  # production process never serves it. This is the one place that wires it. The dashboard reads the
  # requests that Azu::CONFIG.performance_monitor records, which exists when PERFORMANCE_MONITORING=true
  # (.env.development sets it); mounting that same monitor is what fills the dashboard.
  def self.dev_handlers : Array(HTTP::Handler)
    return [] of HTTP::Handler unless Azu::CONFIG.env.development?

    handlers = [Azu::Handler::DevDashboard.new] of HTTP::Handler
    if monitor = Azu::CONFIG.performance_monitor
      handlers << monitor
    end
    handlers
  end
end

require "./mailers/**"
require "./models/**"
require "./policies/**"
require "./requests/**"
require "./validators/**"
require "./ai/**"
require "./services/**"
require "./runs/**"
require "./components/**"
require "./middleware/**"
require "./channels/**"
require "./responses/**"
require "./pages/**"
require "./endpoints/**"

Potluck::ModelRouter.install
