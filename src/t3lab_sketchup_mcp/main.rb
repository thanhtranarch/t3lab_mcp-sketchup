# Loads with SketchUp (Extensions > T3Lab MCP): starts the MCP server and adds the menu and toolbar.
require 'sketchup.rb'
require_relative 't3style'
require_relative 'registry'
require_relative 'conductor'
require_relative 'server'
require_relative 'agent_cursors'
require_relative 'agent_bar'
require_relative 'tools'
require_relative 'manage_tools'

module T3Lab
  module SketchUpMCP
    # What the server needs from SketchUp, kept apart so tests can run the server without it.
    module Host
      module_function

      def model
        Sketchup.active_model
      end

      def version
        Sketchup.version
      end

      def every(seconds, &block)
        UI.start_timer(seconds, true, &block)
      end

      def once(seconds, &block)
        UI.start_timer(seconds, false, &block)
      end

      def cancel(timer)
        UI.stop_timer(timer)
      end
    end

    # The overlay is per model: add it to each model SketchUp opens.
    class ModelWatch < Sketchup::AppObserver
      def onNewModel(model)
        SketchUpMCP.add_overlay(model)
      end

      def onOpenModel(model)
        SketchUpMCP.add_overlay(model)
      end
    end

    def self.add_overlay(model)
      return unless defined?(AgentOverlay) && model.respond_to?(:overlays)

      AgentCursors.overlay ||= AgentOverlay.new
      model.overlays.add(AgentCursors.overlay) unless model.overlays.include?(AgentCursors.overlay)
      AgentCursors.overlay.enabled = true
    rescue StandardError => e
      Log.error("overlay: #{e.message}")
    end

    def self.server
      @server ||= Server.new(Host)
    end

    def self.start
      port = server.start
      UI.messagebox("T3Lab MCP is listening on port #{port}.") if @asked
      port
    rescue StandardError => e
      Log.error("start: #{e.message}")
      UI.messagebox("T3Lab MCP could not start: #{e.message}") if @asked
      nil
    end

    def self.status_text
      s = server
      s.running? ? "T3Lab MCP #{VERSION}: listening on 127.0.0.1:#{s.port}, #{s.calls} calls, Agent Cursors #{AgentCursors.enabled ? 'on' : 'off'}." : "T3Lab MCP #{VERSION}: stopped."
    end

    def self.icon(name)
      File.join(__dir__, 'icons', "#{name}.svg")
    end

    unless file_loaded?(__FILE__)
      AgentCursors.host = Host
      AgentCursors.load
      Sketchup.add_observer(ModelWatch.new)
      add_overlay(Sketchup.active_model) if Sketchup.active_model
      start

      menu = UI.menu('Extensions').add_submenu('T3Lab MCP')
      menu.add_item('Agent Cursors') { AgentCursors.toggle }
      menu.add_item('Status') { UI.messagebox(status_text) }
      menu.add_item('Start server') { @asked = true; start }
      menu.add_item('Stop server') { server.stop }

      cmd = UI::Command.new('Agent Cursors') { AgentCursors.toggle }
      cmd.tooltip = 'T3Lab Agent Cursors'
      cmd.status_bar_text = 'Show what each AI app does in this model through T3Lab MCP'
      cmd.small_icon = cmd.large_icon = icon('agent_cursors')
      cmd.set_validation_proc { AgentCursors.enabled ? MF_CHECKED : MF_UNCHECKED }
      status = UI::Command.new('MCP status') { UI.messagebox(status_text) }
      status.tooltip = 'T3Lab MCP status'
      status.small_icon = status.large_icon = icon('mcp_status')
      bar = UI::Toolbar.new('T3Lab MCP')
      bar.add_item(cmd)
      bar.add_item(status)
      bar.restore
      file_loaded(__FILE__)
    end
  end
end
