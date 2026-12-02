# T3Lab SketchUp MCP: lets Claude, ChatGPT, Cursor and other AI apps work in the open SketchUp model
# through the Model Context Protocol (bridge/t3lab_sketchup_bridge.py speaks MCP; this extension runs the tools).
require 'sketchup.rb'
require 'extensions.rb'

module T3Lab
  module SketchUpMCP
    VERSION = '3.0.0'.freeze
    PLUGIN_DIR = File.join(File.dirname(__FILE__), 't3lab_sketchup_mcp').freeze

    unless file_loaded?(__FILE__)
      ex = SketchupExtension.new('T3Lab MCP', File.join(PLUGIN_DIR, 'main'))
      ex.description = 'AI apps (Claude, ChatGPT, Cursor...) work in this SketchUp model through MCP, with the T3Lab Agent Cursors bar.'
      ex.version = VERSION
      ex.creator = 'T3Lab'
      ex.copyright = '(c) T3Lab'
      Sketchup.register_extension(ex, true)
      file_loaded(__FILE__)
    end
  end
end
