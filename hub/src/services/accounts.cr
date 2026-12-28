module Potluck
  # Deleting an account: the chats go for good, the computers stop, and what stays in the public training record has no
  # name any more. The record itself cannot change, and it never held a name or an email.
  module Accounts
    def self.delete(user : ::User) : Nil
      Potluck.atomically do
        ::Chat.where(user_id: user.id!).all.each { |chat| Conversations.delete(chat) }
        ::Agent.where(user_id: user.id!).all.each { |agent| agent.revoke if agent.revoked_at.nil? }
        user.email = "deleted-#{Random::Secure.hex(12)}@invalid"
        user.password_digest = "!"
        user.handle = nil
        user.role = nil
        user.instructions = nil
        user.save!
      end
    end
  end
end
