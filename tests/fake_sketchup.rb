# A tiny stand-in for the SketchUp Ruby API: enough to load the extension's server, Conductor, Agent Cursors, previews
# and tools, and run get_status / narrate / control tools and the property tools (set_properties, set_attribute,
# delete_entities, create_tag, manage_tags) without SketchUp. Used by tests/*.rb and tests/smoke_bridge.py.
# The model keeps its state as plain data: start_operation copies it, abort_operation puts the copy back (as SketchUp's
# abort_operation undoes the open operation), commit_operation tells the model's observers.
$LOAD_PATH.unshift(File.expand_path('../src/t3lab_sketchup_mcp', __dir__))
require 'tmpdir'
ENV['APPDATA'] ||= Dir.mktmpdir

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
  class ModelObserver; end

  class Color
    def initialize(hex = '#808080')
      @rgb = hex.to_s.delete('#').scan(/../).map { |h| h.to_i(16) }
      @rgb = [128, 128, 128] if @rgb.length < 3
    end

    def to_a
      @rgb + [255]
    end
  end

  Point = Struct.new(:x, :y, :z)
  Box = Struct.new(:min, :max)
  Xform = Struct.new(:origin)

  # A group in the fake model: a view of the model's data for its persistent id.
  class FakeGroup < Group
    attr_reader :persistent_id

    def initialize(model, pid)
      super()
      @model = model
      @persistent_id = pid
    end

    def d
      @model.data[:ents][@persistent_id]
    end

    def valid?
      !d.nil?
    end

    def parent
      @model
    end

    def typename
      'Group'
    end

    def name
      d[:name]
    end

    def name=(v)
      d[:name] = v
    end

    def layer
      @model.layers[d[:layer]]
    end

    def layer=(l)
      d[:layer] = l ? l.name : 'Untagged'
    end

    def material
      d[:material] && @model.materials[d[:material]]
    end

    def material=(m)
      d[:material] = m ? m.name : nil
    end

    def hidden?
      d[:hidden]
    end

    def hidden=(v)
      d[:hidden] = v
    end

    def locked?
      d[:locked]
    end

    def locked=(v)
      d[:locked] = v
    end

    def transformation
      Xform.new(Point.new(*d[:origin]))
    end

    def bounds
      o = d[:origin]
      Box.new(Point.new(*o), Point.new(o[0] + 10, o[1] + 10, o[2] + 10))
    end

    def set_attribute(dict, key, value)
      (d[:attrs][dict] ||= {})[key] = value
    end

    def delete_attribute(dict, key)
      (d[:attrs][dict] || {}).delete(key)
    end

    def attribute_dictionaries
      return nil if d[:attrs].empty?

      d[:attrs].map { |n, h| FakeDict.new(n, h) }
    end
  end

  FakeDict = Struct.new(:name, :h) do
    def each_pair(&b)
      h.each_pair(&b)
    end
  end

  class FakeLayer
    attr_reader :name

    def initialize(model, name)
      @model = model
      @name = name
    end

    def d
      @model.data[:layers][@name]
    end

    def name=(v)
      @model.data[:layers][v] = @model.data[:layers].delete(@name)
      @model.data[:ents].each_value { |e| e[:layer] = v if e[:layer] == @name }
      @name = v
    end

    def color
      Color.new(d[:color])
    end

    def color=(c)
      r, g, b = c.to_a
      d[:color] = format('#%02X%02X%02X', r, g, b)
    end

    def visible?
      d[:visible]
    end

    def visible=(v)
      d[:visible] = v
    end

    def ==(other)
      other.is_a?(FakeLayer) && other.name == name
    end
  end

  class FakeLayers
    include Enumerable

    def initialize(model)
      @model = model
    end

    def each(&b)
      @model.data[:layers].keys.map { |n| FakeLayer.new(@model, n) }.each(&b)
    end

    def length
      @model.data[:layers].length
    end

    def [](key)
      key = @model.data[:layers].keys[key] if key.is_a?(Integer)
      @model.data[:layers].key?(key) ? FakeLayer.new(@model, key) : nil
    end

    def add(name)
      @model.data[:layers][name] ||= { color: '#808080', visible: true }
      FakeLayer.new(@model, name)
    end

    def remove(layer, erase_entities = false)
      @model.data[:layers].delete(layer.name)
      @model.data[:ents].delete_if { |_, e| e[:layer] == layer.name } if erase_entities
      @model.data[:ents].each_value { |e| e[:layer] = 'Untagged' if e[:layer] == layer.name }
    end
  end

  class FakeMaterial
    attr_reader :name

    def initialize(model, name)
      @model = model
      @name = name
    end

    def d
      @model.data[:materials][@name]
    end

    def display_name
      @name
    end

    def color
      Color.new(d[:color])
    end

    def alpha
      d[:alpha]
    end

    def texture
      nil
    end
  end

  class FakeMaterials
    include Enumerable

    def initialize(model)
      @model = model
    end

    def each(&b)
      @model.data[:materials].keys.map { |n| FakeMaterial.new(@model, n) }.each(&b)
    end

    def length
      @model.data[:materials].length
    end

    def [](name)
      @model.data[:materials].key?(name) ? FakeMaterial.new(@model, name) : nil
    end
  end

  class FakeEntities
    include Enumerable

    def initialize(model)
      @model = model
    end

    def each(&b)
      @model.data[:ents].keys.map { |pid| FakeGroup.new(@model, pid) }.each(&b)
    end

    def length
      @model.data[:ents].length
    end

    def erase_entities(list)
      Array(list).each { |e| @model.data[:ents].delete(e.persistent_id) }
    end

    # test helper: a new group (what create_box makes)
    def add_fake_group(name)
      pid = (@model.data[:ents].keys.max || 100) + 1
      @model.data[:ents][pid] = { name: name, layer: 'Untagged', material: nil, hidden: false, locked: false,
                                  origin: [0.0, 0.0, 0.0], attrs: {} }
      FakeGroup.new(@model, pid)
    end
  end

  class FakeModel
    attr_accessor :ops, :data

    def initialize
      @ops = []
      @observers = []
      @saved = nil
      @data = {
        ents: {
          101 => { name: 'Wall A', layer: 'Walls', material: 'Brick', hidden: false, locked: false, origin: [0.0, 0.0, 0.0], attrs: {} },
          102 => { name: 'Wall B', layer: 'Walls', material: nil, hidden: false, locked: false, origin: [100.0, 0.0, 0.0],
                   attrs: { 'T3' => { 'mark' => 'W2' } } }
        },
        layers: { 'Untagged' => { color: '#000000', visible: true }, 'Walls' => { color: '#CC0000', visible: true } },
        materials: { 'Brick' => { color: '#AA4422', alpha: 1.0 }, 'Glass' => { color: '#88CCFF', alpha: 0.4 } }
      }
    end

    def path; 'C:/Projects/House.skp'; end
    def title; 'House'; end
    def modified?; false; end
    def options; { 'UnitsOptions' => { 'LengthUnit' => 4 } }; end
    def entities; FakeEntities.new(self); end
    def active_entities; entities; end
    def definitions; []; end
    def layers; FakeLayers.new(self); end
    def materials; FakeMaterials.new(self); end
    def pages; []; end
    def selection; []; end
    def active_path; nil; end

    def add_observer(o)
      @observers << o unless @observers.include?(o)
      true
    end

    def start_operation(name, _disable_ui)
      @ops << [:start, name]
      @saved = Marshal.load(Marshal.dump(@data))
    end

    def commit_operation
      @ops << [:commit]
      @saved = nil
      @observers.each { |o| o.onTransactionCommit(self) if o.respond_to?(:onTransactionCommit) }
    end

    def abort_operation
      @ops << [:abort]
      @data = @saved if @saved
      @saved = nil
    end

    # test helper: the person changes the model in SketchUp (one operation)
    def user_edit
      start_operation('User edit', true)
      yield @data
      commit_operation
    end

    def find_entity_by_persistent_id(id)
      @data[:ents].key?(id) ? FakeGroup.new(self, id) : nil
    end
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

require 'json'
module T3Lab; module SketchUpMCP; VERSION = '1.0.0'; end; end
require 't3style'
require 'registry'
require 'conductor'
require 'server'
require 'wire_auth'
require 'preview'
require 'agent_cursors'
require 'tools'
require 'manage_tools'
T3Lab::SketchUpMCP::AgentCursors.host = FakeHost
T3Lab::SketchUpMCP::AgentCursors.load

# What main.rb attaches in SketchUp: commits, undos and redos make previews stale.
class FakeChanges < Sketchup::ModelObserver
  def onTransactionCommit(model)
    T3Lab::SketchUpMCP::Preview.model_changed(model)
  end
end
Sketchup.active_model.add_observer(FakeChanges.new)

# Extra tools for the bridge smoke test (the same names as tests/mock_autocad.py in T3Lab CAD MCP).
R = T3Lab::SketchUpMCP::Registry
R.add('fail', 'Fail', 'always fails') { |_a, _c| raise T3Lab::SketchUpMCP::ToolError, 'mock failure' }
R.add('update_entities', 'Update', 'mock write', kind: :write) { |a, _c| { 'echo' => a } }
R.add('slow', 'Slow', 'sleeps', props: { 's' => R.num('seconds') }) { |a, _c| sleep(a['s'].to_f); { 'slept' => a['s'] } }
# a preview tool that creates a group (create_box needs SketchUp's geometry)
R.add('make_group', 'Make group', 'mock create', kind: :write, action: 'create', preview: true,
      props: { 'name' => R.str('name') }) do |a, ctx|
  g = Sketchup.active_model.active_entities.add_fake_group(a['name'].to_s)
  ctx.created(g)
  { 'id' => g.persistent_id }
end
