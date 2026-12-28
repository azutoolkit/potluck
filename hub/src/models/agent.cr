require "cql"

# An AI agent a person lets in. Only the digest of its token is kept, so the token cannot be read back from here.
class Agent
  include CQL::ActiveRecord::Model(Int64)
  db_context PotluckDB, :agents

  property user_id : Int64
  property name : String
  property token_digest : String
  # The last four characters, to tell tokens apart on the page.
  property token_hint : String
  # What this computer may do: "train", "answer" for chats, and for maintainers "judge" and "mesh", the hub's own node.
  property kind : String?
  # The key it signs its work with, set by its first piece of work and never changed.
  property public_key : String?
  # Its key, address and state in the mesh: see `Potluck::Answerers`.
  property mesh_owner : String?
  property mesh_door : String?
  property mesh_node : String?
  property mesh_file : String?
  property mesh_seen_at : Time?
  property approved_by : Int64?
  property approved_at : Time?
  property last_used_at : Time?
  property revoked_at : Time?
  property created_at : Time?
  property updated_at : Time?

  belongs_to :user, User, foreign_key: :user_id

  def initialize(@user_id : Int64, @name : String, @token_digest : String, @token_hint : String, @last_used_at : Time? = nil, @revoked_at : Time? = nil, @kind : String? = "train")
  end

  # The agent with this token digest, unless its person revoked it.
  def self.active(digest : String) : Agent?
    agent = find_by(token_digest: digest)
    agent if agent && agent.revoked_at.nil?
  end

  # Who calls with the token that has this digest, or nil: what the gate asks (src/initializers/agents.cr).
  def self.admit(digest : String) : Azu::Auth::Agent?
    agent = active(digest) || return
    principal = agent.principal || return
    agent.used
    principal
  end

  KINDS       = %w(train answer judge mesh)
  MAINTAINERS = %w(judge mesh)

  # Who calls when this computer does: an agent acting for its person, with the scope of its kind and no other. What only
  # maintainers' computers do ends when the person stops being one.
  def principal : Azu::Auth::Agent?
    person = User.find?(user_id) || return
    return if person.gone?
    scope = kind || "train"
    return unless KINDS.includes?(scope)
    return if MAINTAINERS.includes?(scope) && !person.maintainer?
    # Only training and judging hand in files.
    permissions = {"train", "judge"}.includes?(scope) ? [scope, "files"] : [scope]
    Azu::Auth::Agent.new("agent-#{id}", name, permissions: permissions, delegator: person.principal)
  end

  # The computer behind a principal, or nil.
  def self.of(principal : Azu::Auth::Principal) : Agent?
    principal.id.lchop?("agent-").try(&.to_i64?).try { |id| find?(id) }
  end

  # Notes when the agent last called, at most once a minute. It writes this one column: saving the whole record could
  # undo a revocation made meanwhile.
  def used : Nil
    now = Time.utc
    return if (last = last_used_at) && now - last < 1.minute
    Agent.update_by({:id => id!} of Symbol => DB::Any, {:last_used_at => now} of Symbol => DB::Any)
  end

  # From here on the token opens nothing.
  def revoke : Nil
    Agent.update_by({:id => id!} of Symbol => DB::Any, {:revoked_at => Time.utc} of Symbol => DB::Any)
  end
end

AgentAccess.lookup = ->(digest : String) { Agent.admit(digest) }
