require "../training/rounds"

module Potluck
  # The members' computers that answer chats, once a maintainer approved them.
  #
  # Two things keep others out. The mesh lets in only the keys of approved computers. And the hub sends each question to one
  # computer by name, which it picks here from those that are approved now: a removed one gets nothing from that moment on, also
  # while the mesh still knows it.
  module Answerers
    # The hub's node says every few seconds who is there.
    SEEN = 30.seconds
    KEY  = /\A[0-9a-f]{64}\z/
    # What mesh-llm calls a file it was given.
    FILE = "local-gguf/sha256-"

    # A computer that can be asked now.
    record Computer, id : Int64, node : String, file : String do
      # The name `ModelRouter` understands.
      def address : String
        "mesh/#{node}/#{file}"
      end
    end

    # What the hub's node reports about a computer it is connected with.
    struct There
      include JSON::Serializable

      getter owner : String
      getter node : String
      getter models : Array(String)
    end

    @@busy = Hash(Int64, Int32).new(0)
    # Whom the hub's node lets in, as it said last.
    @@let_in = Set(String).new
    # Since when the hub's node starts anew, which it does when somebody was approved or removed.
    @@closed_at : Time? = nil
    @@lock = Mutex.new
    @@counting = Mutex.new

    # --- what the computers say ---

    # A computer says who it is and how it is reached. The key is bound by the first call.
    def self.introduce(agent : ::Agent, owner : String, door : String) : Nil
      if known = agent.mesh_owner
        raise Rounds::Refused.new("This computer has another key now. Add it again on the hub", HTTP::Status::CONFLICT) unless known == owner
      else
        taken = ::Agent.where(mesh_owner: owner).all.any?(&.revoked_at.nil?)
        raise Rounds::Refused.new("Another computer has this key", HTTP::Status::CONFLICT) if taken
        change(agent, {:mesh_owner => owner} of Symbol => DB::Any)
      end
      change(agent, {:mesh_door => door} of Symbol => DB::Any) unless agent.mesh_door == door
    end

    # The hub's own node: a computer of the kind "mesh" that a maintainer runs beside the hub, while it is there.
    def self.center : ::Agent?
      since = now - 2.minutes
      ::Agent.where(kind: "mesh").where { mesh_seen_at > since }.order(id: :desc).all.find { |agent| active?(agent) && agent.mesh_door.presence }
    end

    # Whether the hub's node would open for this computer. Only then is it worth knowing where the door is: a computer that
    # knocks too early tries for minutes and does nothing else.
    def self.let_in?(agent : ::Agent) : Bool
      @@lock.synchronize { @@let_in.includes?(agent.mesh_owner || "") }
    end

    # The hub's node says who is there. Everybody else is not.
    def self.report(center : ::Agent, there : Array(There), let_in : Array(String) = [] of String) : Nil
      @@lock.synchronize do
        closed = let_in.empty? && !@@let_in.empty?
        # A computer is connected a moment before its model is there.
        @@closed_at = closed ? now : (there.all?(&.models.empty?) ? @@closed_at : nil)
        @@let_in = let_in.to_set
      end
      change(center, {:mesh_seen_at => now} of Symbol => DB::Any)
      found = there.to_h { |one| {one.owner, one} }
      approved.each do |agent|
        one = found[agent.mesh_owner]?
        file = one.try(&.models.compact_map(&.lchop?(FILE)).find(&.matches?(KEY)))
        if one && file && one.node.matches?(KEY)
          change(agent, {:mesh_node => one.node, :mesh_file => file, :mesh_seen_at => now} of Symbol => DB::Any)
        elsif agent.mesh_seen_at
          change(agent, {:mesh_seen_at => nil} of Symbol => DB::Any)
        end
      end
    end

    # --- people ---

    def self.approved : Array(::Agent)
      ::Agent.where(kind: "answer").order(id: :asc).all.select { |agent| approved?(agent) }
    end

    def self.approved?(agent : ::Agent) : Bool
      !agent.approved_at.nil? && !agent.mesh_owner.nil? && active?(agent)
    end

    # A maintainer lets a computer answer. It must have called before, so that its key is known.
    def self.approve(maintainer : ::User, id : Int64) : Nil
      agent = find(id)
      raise Rounds::Refused.new("This computer has not called yet") unless agent.mesh_owner
      change(agent, {:approved_by => maintainer.id!, :approved_at => now} of Symbol => DB::Any)
    end

    # A maintainer takes a computer out. Its token is worth nothing from then on, so it would have to be added and approved anew.
    def self.remove(id : Int64) : Nil
      find(id).revoke
    end

    # For the maintainers' page. A computer's name is for its owner only, so it has a number here.
    def self.desk
      agents = ::Agent.where(kind: "answer").order(id: :asc).all.select { |agent| active?(agent) && agent.mesh_owner }
      reported = ::Report.where(state: "open").all.compact_map(&.agent_id).tally
      agents.map do |agent|
        {id: agent.id, owner: Views.name(::User.find!(agent.user_id)), approved: approved?(agent), on: there?(agent), answers: answers([agent.id!]),
         reported: reported[agent.id!]? || 0}
      end
    end

    # --- asking ---

    # The computers that can answer with this model now, the least busy first.
    def self.free(model : String) : Array(Computer)
      file = ::ReleasedModel.find_by(name: model, status: "released").try(&.file.presence) || return [] of Computer
      found = approved.compact_map do |agent|
        node = agent.mesh_node
        Computer.new(agent.id!, node, file) if node && agent.mesh_file == file && there?(agent)
      end
      busy = @@lock.synchronize { @@busy.dup }
      found.shuffle!.sort_by! { |computer| busy[computer.id]? || 0 }
    end

    # A computer that can answer with this model, other than those *tried*. While the hub's node starts anew nobody can be
    # reached for some seconds, and it is worth waiting for that.
    def self.pick(model : String, tried : Array(Int64)) : Computer?
      loop do
        found = free(model).find { |computer| !tried.includes?(computer.id) }
        return found if found || !opening?
        sleep 250.milliseconds
      end
    end

    # The longest that a new start is waited for.
    OPENING = 20.seconds

    private def self.opening? : Bool
      @@lock.synchronize { @@closed_at.try { |time| time > now - OPENING } || false }
    end

    # Counts the answer that is written during the block.
    def self.busy(computer : Computer, & : ->) : Nil
      @@lock.synchronize { @@busy[computer.id] += 1 }
      begin
        yield
      ensure
        @@lock.synchronize { @@busy.delete(computer.id) if (@@busy[computer.id] -= 1) <= 0 }
      end
    end

    # Notes that a computer answered *asker*. What people answer themselves does not count.
    def self.answered(id : Int64, asker : ::User) : Nil
      agent = ::Agent.find?(id)
      return if agent.nil? || agent.user_id == asker.id
      @@counting.synchronize do
        if day = ::AnswerDay.find_by(agent_id: id, day: today)
          ::AnswerDay.update_by({:id => day.id!} of Symbol => DB::Any, {:answers => day.answers + 1} of Symbol => DB::Any)
        else
          ::AnswerDay.new(id, today, 1).save!
        end
      end
    end

    # How many chats these computers answered, of the last 30 days when *lately*.
    def self.answers(ids : Array(Int64), lately : Bool = false) : Int64
      return 0_i64 if ids.empty?
      since = (now - 30.days).to_s("%F")
      ::AnswerDay.where(agent_id: ids).all.sum(0_i64) { |day| lately && day.day < since ? 0 : day.answers }
    end

    def self.answers(person : ::User, lately : Bool = false) : Int64
      answers(::Agent.where(user_id: person.id!, kind: "answer").all.map(&.id!), lately)
    end

    def self.there?(agent : ::Agent) : Bool
      agent.mesh_seen_at.try { |time| time > now - SEEN } || false
    end

    # --- helpers ---

    private def self.active?(agent : ::Agent) : Bool
      agent.revoked_at.nil? && !agent.principal.nil?
    end

    private def self.find(id : Int64) : ::Agent
      agent = ::Agent.find_by(id: id, kind: "answer")
      raise Rounds::Refused.new("There is no such computer", HTTP::Status::NOT_FOUND) unless agent && active?(agent)
      agent
    end

    # Writes only these columns: saving the whole record could undo a removal made meanwhile.
    private def self.change(agent : ::Agent, values : Hash(Symbol, DB::Any)) : Nil
      ::Agent.update_by({:id => agent.id!} of Symbol => DB::Any, values)
    end

    private def self.now : Time
      Azu::Clock.now.to_utc
    end

    private def self.today : String
      now.to_s("%F")
    end
  end
end
