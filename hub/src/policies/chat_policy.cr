module Potluck
  # Who may do what with one chat. An endpoint asks:
  #
  #   authorize chat, ChatPolicy, :read?   # 403 unless the answer is yes
  #   allowed?(chat, ChatPolicy, :read?)   # the answer itself
  #
  # `principal` asks and `record` is the chat. There are also `role?(:admin)`, and `agent?` and
  # `human?`, which tell an AI agent from a person.
  struct ChatPolicy
    include Azu::Policy(::Chat)

    def read? : Bool
      owner?
    end

    # The person the record belongs to. An agent has an id of its own, so it is never the owner.
    private def owner? : Bool
      human? && record.user_id.to_s == principal.id
    end
  end
end
