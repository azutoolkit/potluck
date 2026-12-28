require "./hub"

# Start your server
# Add Handlers to your App Server
Potluck::Settings.check!
Potluck.start Potluck.handlers
