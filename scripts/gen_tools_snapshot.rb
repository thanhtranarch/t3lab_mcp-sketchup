# Writes bridge/tools_snapshot.json (the list the bridge serves while SketchUp is closed) from the Ruby registry.
#   ruby scripts/gen_tools_snapshot.rb [--check]
require_relative '../tests/fake_sketchup'
TEST_ONLY = %w[fail update_entities slow make_group].freeze
path = File.expand_path('../bridge/tools_snapshot.json', __dir__)
tools = T3Lab::SketchUpMCP::Registry.list.reject { |t| TEST_ONLY.include?(t['name']) }
text = JSON.pretty_generate('tools' => tools) + "\n"
if ARGV.include?('--check')
  same = File.exist?(path) && File.read(path, encoding: 'UTF-8') == text
  puts same ? "tools_snapshot.json up to date (#{tools.length} tools)" : 'tools_snapshot.json is stale: run ruby scripts/gen_tools_snapshot.rb'
  exit(same ? 0 : 1)
end
File.write(path, text)
puts "#{path}: #{tools.length} tools"
