# Says who is a maintainer. Only someone with access to the server can, so there is no page for it:
#
#   crystal run src/maintainer.cr -- grant ana@example.com
#   crystal run src/maintainer.cr -- revoke ana@example.com
require "./hub"

action, email = ARGV[0]?, ARGV[1]?
abort "Usage: maintainer grant|revoke EMAIL" unless email && action.in?("grant", "revoke")
user = User.find_by(email: email.downcase) || abort "Nobody has an account with that email"
user.role = action == "grant" ? "maintainer" : nil
user.save!
puts "Done: #{user.handle} is #{action == "grant" ? "a maintainer" : "no maintainer any more"}"
