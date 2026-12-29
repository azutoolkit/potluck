require "./chat/answerers"

module Potluck
  # What a new hub still needs, for the maintainers' page. Each step says what is true now, not what somebody ticked.
  module FirstSteps
    record Step, done : Bool, title : String, how : String, command : String = "" do
      include JSON::Serializable
    end

    def self.list(address : String) : Array(Step)
      # Set by compose.yml, where the programs are in containers.
      docker = Azu::Env.fetch("STARTED_WITH", "") == "compose"
      invite = docker ? "docker compose exec hub ./start.sh ./maintainer invite" : "maintainer invite #{address}"
      example = "#{docker ? "docker compose run --rm maintain" : "potluck"} example first-run --propose #{address}"
      maintain = docker ? "docker compose run --rm maintain" : "potluck maintain #{address}"
      steps = [
        Step.new(::User.where(role: "maintainer").count > 1, "A second maintainer", "Runs and models need two people. On the server, this prints a link for the other one:", invite),
        Step.new(calling?("judge"), "Judging", "One command judges the work, connects the computers that answer, and answers chats itself. It runs beside the hub. Another maintainer can start `potluck judge` to help:", maintain),
        Step.new(::TrainingRun.where { id > 0 }.count > 0, "A first run", "This makes a tiny run to try everything, and proposes it. Then the other maintainer approves it here. Use the computer that judges, because the hidden test stays on it:", example),
        Step.new(answers?, "Somebody who answers chats", "Set AI_URL to a server of the hub's own. Sensitive questions go nowhere else. With MESH_URL, members' computers answer the others. The README says how."),
      ]
      steps << Step.new(false, "A safety check", "Chats are unchecked now, which only a hub under development allows. Set SAFETY_MODEL and SAFETY_URL.") unless Settings.safety?
      steps
    end

    private def self.calling?(kind : String) : Bool
      since = Azu::Clock.now.to_utc - 5.minutes
      ::Agent.where(kind: kind).where { last_used_at > since }.all.any?(&.revoked_at.nil?)
    end

    private def self.answers? : Bool
      !Azu::Env.fetch("AI_URL", "").empty?
    end
  end
end
