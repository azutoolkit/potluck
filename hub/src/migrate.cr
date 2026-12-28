# Brings the database up to date, for servers without the azu command: `bin/migrate`. In development use `azu db:migrate`.
require "azu/env"
Azu::Env.load_all
require "azu"
require "./initializers/cql_config"
require "./db/schema"
require "./db/migrations/**"

CQL::Migrator.new(PotluckDB, CQL::MigratorConfig.new(auto_sync: false)).up
puts "The database is up to date"
