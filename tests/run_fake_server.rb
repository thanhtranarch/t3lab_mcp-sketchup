# Runs the real T3Lab SketchUp MCP server on the fake SketchUp API (tests/smoke_bridge.py):
#   T3LABSKETCHUP_PORT_RANGE=49921-49921 ruby tests/run_fake_server.rb
require_relative 'fake_sketchup'
server = T3Lab::SketchUpMCP::Server.new(FakeHost)
port = server.start
$stdout.puts "fake sketchup on #{port}"
$stdout.flush
loop do
  FakeHost.tick
  sleep 0.02
end
