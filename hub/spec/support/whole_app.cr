require "../spec_helper"
require "azu/testing"

# The app's own chain, built once: a handler belongs to one chain. Each client in front of it is a browser of its own.
class WholeApp
  include HTTP::Handler
  CHAIN = Azu::App.default.dispatcher(Potluck.handlers)

  def call(context : HTTP::Server::Context)
    CHAIN.call(context)
  end
end
