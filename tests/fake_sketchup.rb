# A tiny stand-in for the SketchUp Ruby API: enough to load the extension's server, Conductor, Agent Cursors and
# tools, and run get_status / narrate / control tools without SketchUp. Used by tests/*.rb and tests/smoke_bridge.py.
$LOAD_PATH.unshift(File.expand_path('../src/t3lab_sketchup_mcp', __dir__))
ENV['APPDATA'] ||= Dir.mktmpdir rescue nil

module Sketchup
  class Entity; end
  class Face < Entity; end
  class Edge < Entity; end
  class Group < Entity; end
  class ComponentInstance < Entity; end
  class Text < Entity; end
  class Dimension < Entity; end
  class ConstructionLine < Entity; end
  class ConstructionPoint < Entity; end

  class FakeModel
    attr_accessor :ops
    def initialize; @ops = []; end
    def path; 'C:/Projects/House.skp'; end
    def title; 'House'; end
    def modified?; false; end
    def options; { 'UnitsOptions' => { 'LengthUnit' => 4 } }; end
    def active_entities; []; end
    def definitions; []; end
    def layers; [1, 2]; end
    def materials; []; end
    def pages; []; end
    def selection; []; end
    def active_path; nil; end
    def start_operation(name, _disable_ui); @ops << [:start, name]; end
    def commit_operation; @ops << [:commit]; end
    def abort_operation; @ops << [:abort]; end
    def find_entity_by_persistent_id(_id); nil; end
  end

  def self.active_model; @model ||= FakeModel.new; end
  def self.version; '26.0.0'; end
end

module FakeHost
  @timers = []
  class << self
    attr_reader :timers
    def model; Sketchup.active_model; end
    def version; Sketchup.version; end
    def every(_s, &b); @timers << b; @timers.length; end
    def once(_s, &b); b.call; end
    def cancel(_t); @timers.clear; end
    def tick; @timers.each(&:call); end
  end
end

require 'tmpdir'
require 'json'
module T3Lab; module SketchUpMCP; VERSION = '1.0.0'; end; end
require 't3style'
require 'registry'
require 'conductor'
require 'server'
require 'agent_cursors'
require 'tools'
require 'manage_tools'
T3Lab::SketchUpMCP::AgentCursors.host = FakeHost
T3Lab::SketchUpMCP::AgentCursors.load

# Extra tools for the bridge smoke test (the same names as tests/mock_autocad.py in T3Lab CAD MCP).
R = T3Lab::SketchUpMCP::Registry
R.add('fail', 'Fail', 'always fails') { |_a, _c| raise T3Lab::SketchUpMCP::ToolError, 'mock failure' }
R.add('update_entities', 'Update', 'mock write', kind: :write) { |a, _c| { 'echo' => a } }
R.add('slow', 'Slow', 'sleeps', props: { 's' => R.num('seconds') }) { |a, _c| sleep(a['s'].to_f); { 'slept' => a['s'] } }
