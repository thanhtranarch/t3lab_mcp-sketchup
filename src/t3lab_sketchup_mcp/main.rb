# Loads with SketchUp (Extensions > T3Lab MCP): starts the MCP server and adds the menu and toolbar.
require 'sketchup.rb'
require 'tmpdir'
require_relative 't3style'
require_relative 'registry'
require_relative 'conductor'
require_relative 'server'
require_relative 'wire_auth'
require_relative 'preview'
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

    # The overlay is per model: add it to each model SketchUp opens. A model opened or created again ends its previews.
    class ModelWatch < Sketchup::AppObserver
      def onNewModel(model)
        SketchUpMCP.add_overlay(model)
        SketchUpMCP.watch_changes(model, true)
      end

      def onOpenModel(model)
        SketchUpMCP.add_overlay(model)
        SketchUpMCP.watch_changes(model, true)
      end
    end

    # Review before apply: every commit, undo and redo in a model (by the person, another extension or an AI call) makes
    # the previews of that model stale. [ASSUMPTION - NEEDS VERIFICATION in SketchUp: these ModelObserver callbacks fire
    # for every operation, undo and redo, synchronously; https://ruby.sketchup.com/Sketchup/ModelObserver.html.
    # The preview's fingerprint of the touched entities (preview.rb) is checked at apply as well, in case one does not.]
    class ModelChanges < Sketchup::ModelObserver
      def onTransactionCommit(model)
        Preview.model_changed(model)
      end

      def onTransactionUndo(model)
        Preview.model_changed(model)
      end

      def onTransactionRedo(model)
        Preview.model_changed(model)
      end
    end

    def self.watch_changes(model, reopened = false)
      return unless model

      Preview.model_opened(model) if reopened
      @changes ||= ModelChanges.new
      model.add_observer(@changes)   # SketchUp ignores a second add of the same observer [ASSUMPTION]
    rescue StandardError => e
      Log.error("observer: #{e.message}")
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

    # Extensions > T3Lab MCP > MCP Connection (called MCP Settings before): %APPDATA%/T3LabSketchUp/t3lab_mcp_settings.py (the window shared by every
    # T3Lab MCP: connect AI apps, what they may do) with the Python install.ps1 used (python.txt), else one on PATH.
    def self.open_settings
      dir = data_dir
      script = File.join(dir, 't3lab_mcp_settings.py')
      return UI.messagebox("MCP Connection is missing: #{script}\nRun scripts/install.ps1 again.") unless File.exist?(script)

      python = settings_python(dir)
      return UI.messagebox('No Python 3 found. Run scripts/install.ps1 again: it records the one it uses.') unless python

      Process.detach(Process.spawn(python, '-I', script, '--host=SketchUp'))
    rescue StandardError => e
      Log.error("settings: #{e.message}")
      UI.messagebox("Could not open MCP Connection: #{e.message}")
    end

    def self.settings_python(dir)
      recorded = File.join(dir, 'python.txt')
      exe = File.exist?(recorded) ? File.read(recorded, mode: 'r:bom|utf-8').strip : nil
      exe = nil unless exe && File.exist?(exe)
      exe ||= ENV.fetch('PATH', '').split(File::PATH_SEPARATOR).reject { |d| d.include?('WindowsApps') }
                 .map { |d| File.join(d.delete('"'), 'python.exe') }.find { |p| File.exist?(p) }
      return nil unless exe

      windowed = File.join(File.dirname(exe), 'pythonw.exe')   # no console window behind it
      File.exist?(windowed) ? windowed : exe
    end

    # The owner's choice (2026-12-18, orange; ink + T3Lab orange gradient): 24 px for the large toolbar, 16 px (drawn on
    # whole pixels) for the small one. The light set: SketchUp on Windows has no dark theme. [NEEDS VERIFICATION in SketchUp on a dark macOS toolbar]
    def self.icon(name, size)
      File.join(__dir__, 'icons', "mcp_#{name}-#{size}.png")
    end

    def self.data_dir
      File.join(ENV['APPDATA'] || Dir.home, 'T3LabSketchUp')
    end

    # Update (toolbar and menu; it replaces Start server, Stop server and Status): t3lab_update.py (shared by every T3Lab MCP)
    # checks GitHub. A newer release asks "Update to X.Y.Z? (installed A.B.C)" and installs only after Yes, in a console window,
    # the extension into this SketchUp's Plugins folder; No changes nothing. With nothing newer, no release or no network,
    # the MCP server restarts (the old Stop + Start) and the answer shows its status (the old Status).
    def self.update
      script = File.join(data_dir, 't3lab_update.py')
      python = settings_python(data_dir)
      info = nil
      why = if !File.exist?(script) then 'the updater is missing, install again'
            elsif !python then 'no Python 3 found'
            else
              info = check_update(python, script)
              info ? nil : 'no answer from the updater'
            end
      return offer_update(info, python, script) if info && info['state'] == 'update'

      head = info ? info['headline'] : "Couldn't check for updates (#{why})."
      server.stop
      start
      UI.messagebox("#{head} MCP server reloaded.\n\n#{status_text}")
    rescue StandardError => e
      Log.error("update: #{e.message}")
      UI.messagebox("Update failed: #{e.message}")
    end

    # t3lab_update.py --check --lines into a file (pythonw has no stdout to read), 15 s at most: key => value.
    def self.check_update(python, script)
      out = File.join(Dir.tmpdir, "t3lab_update_#{Process.pid}.txt")
      File.delete(out) if File.exist?(out)
      pid = Process.spawn(python, '-I', script, '--host=SketchUp', '--check', '--lines', "--out=#{out}")
      deadline = Time.now + 15
      until Process.wait(pid, Process::WNOHANG)
        if Time.now > deadline
          Process.kill('KILL', pid) rescue nil
          return nil
        end
        sleep 0.1
      end
      return nil unless File.exist?(out)

      info = File.read(out, mode: 'r:bom|utf-8').lines.map { |l| l.chomp.split('=', 2) }.select { |kv| kv.length == 2 }.to_h
      info['state'] ? info : nil
    ensure
      File.delete(out) if out && File.exist?(out) rescue nil
    end

    def self.offer_update(info, python, script)
      latest = info['latest'].to_s
      installable = info['installable'] == '1' && latest.match?(/\A\d+\.\d+\.\d+\z/)
      text = "#{info['headline']}\n\n#{info['plan']}#{installable ? '' : "\n\nOpen the release page?"}"
      return unless UI.messagebox(text, MB_YESNO) == IDYES   # No: nothing changes

      if installable
        console = python.sub(/pythonw\.exe\z/i, 'python.exe')
        args = [console, '-I', script, '--host=SketchUp', '--install', "--expect=#{latest}", '--pause']
        plugins = Sketchup.find_support_file('Plugins')
        args << "--plugins=#{plugins}" if plugins
        Process.detach(Process.spawn(*args))
        UI.messagebox("The update to #{latest} runs in its own window and says Done when it has finished. Then restart SketchUp.")
      elsif info['page'].to_s.start_with?('https://github.com/thanhtranarch/t3lab_mcp-sketchup/releases')
        UI.openURL(info['page'])
      end
    end

    # MCP Connection and the Agent Bar draw in the app's theme when theirs is auto: SketchUp on Windows has no dark theme, so
    # light while SketchUp runs; the file goes when it quits (no app: Night). The Mac SketchUp follows macOS, which Ruby
    # cannot read here: no file there, so Night unless the user picks Paper in MCP Connection.
    def self.host_theme_file
      File.join(ENV['APPDATA'] || Dir.home, 'T3LabSketchUp', 'host_theme')
    end

    def self.write_host_theme(on)
      return unless Sketchup.platform == :platform_win

      path = host_theme_file
      if on
        Dir.mkdir(File.dirname(path)) unless File.directory?(File.dirname(path))
        File.write(path, 'light')
      elsif File.exist?(path)
        File.delete(path)
      end
    rescue StandardError => e
      Log.error("host theme: #{e.message}")
    end

    class QuitWatch < Sketchup::AppObserver
      def onQuit
        SketchUpMCP.write_host_theme(false)
      end
    end

    unless file_loaded?(__FILE__)
      write_host_theme(true)
      Sketchup.add_observer(QuitWatch.new)
      AgentCursors.host = Host
      AgentCursors.load
      Sketchup.add_observer(ModelWatch.new)
      add_overlay(Sketchup.active_model) if Sketchup.active_model
      watch_changes(Sketchup.active_model)
      start

      # Toolbar and menu, the owner's order (2026-12-18): Agent Cursors, MCP Connection, Update (the same three buttons as the
      # Revit and AutoCAD ribbons). Start / Stop and Status are gone: the server starts with SketchUp, Update restarts it,
      # MCP Connection > Details shows its status.
      cmd = UI::Command.new('Agent Cursors') { AgentCursors.toggle }
      cmd.tooltip = 'T3Lab Agent Cursors'
      cmd.status_bar_text = 'Show what each AI app does in this model through T3Lab MCP'
      cmd.large_icon = icon('cursors', 24)
      cmd.small_icon = icon('cursors', 16)
      cmd.set_validation_proc { AgentCursors.enabled ? MF_CHECKED : MF_UNCHECKED }
      connection = UI::Command.new('MCP Connection') { open_settings }
      connection.tooltip = 'T3Lab MCP Connection'
      connection.status_bar_text = 'Connect this extension to AI apps (Claude, Codex, Cursor, VS Code, Gemini...) with one button, ' \
                                   'check their status and the MCP server (Details)'
      connection.large_icon = icon('settings', 24)
      connection.small_icon = icon('settings', 16)
      updater = UI::Command.new('Update') { update }
      updater.tooltip = 'T3Lab MCP Update'
      updater.status_bar_text = 'Update to the latest version (asks first), or restart the MCP server when this is the latest'
      updater.large_icon = icon('reload', 24)
      updater.small_icon = icon('reload', 16)

      menu = UI.menu('Extensions').add_submenu('T3Lab MCP')
      [cmd, connection, updater].each { |c| menu.add_item(c) }
      bar = UI::Toolbar.new('T3Lab MCP')
      [cmd, connection, updater].each { |c| bar.add_item(c) }
      bar.restore
      file_loaded(__FILE__)
    end
  end
end
