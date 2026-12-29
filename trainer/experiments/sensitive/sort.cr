# Lets the hub's own check sort questions: the scores of the texts in a JSON file, in the same groups.
require "json"
require "../../../hub/src/services/chat/sensitive"

puts Hash(String, Array(String)).from_json(File.read(ARGV[0])).transform_values(&.map { |text| Potluck::Sensitive.score(text) }).to_json
