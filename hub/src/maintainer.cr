# Says who is a maintainer. Only someone with access to the server can, so there is no page for it:
#
#   crystal run src/maintainer.cr -- invite                     a link for one person, for two days
#   crystal run src/maintainer.cr -- grant ana@example.com
#   crystal run src/maintainer.cr -- revoke ana@example.com
require "./hub"

action, email = ARGV[0]?, ARGV[1]?
if action == "invite"
  hub = (email || "http://localhost:#{Azu::CONFIG.port}").rchop('/')
  puts "Whoever opens this link first becomes a maintainer. It works once, for two days:\n\n  #{hub}/invite/#{Potluck::Invites.make}\n"
  exit
end
abort "Usage: maintainer invite [HUB] | grant EMAIL | revoke EMAIL" unless email && action.in?("grant", "revoke")
user = User.find_by(email: email.downcase) || abort "Nobody has an account with that email"
user.role = action == "grant" ? "maintainer" : nil
user.save!
puts "Done: #{user.handle} is #{action == "grant" ? "a maintainer" : "no maintainer any more"}"
