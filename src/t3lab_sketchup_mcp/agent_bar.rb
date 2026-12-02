require 'json'

module T3Lab
  module SketchUpMCP
    # The Agent Cursors bar: an HtmlDialog (ui/agent_bar.html) that gets the whole state with render(view).
    # A 1 s timer keeps "12 s ago" and the running seconds fresh while the dialog is open.
    class AgentBar
      PREF_KEY = 'T3LabAgentCursors'.freeze

      def initialize
        @dialog = UI::HtmlDialog.new(
          dialog_title: T3Style::TITLE, preferences_key: PREF_KEY, scrollable: false, resizable: true,
          width: 340, height: 640, min_width: 280, min_height: 360, style: UI::HtmlDialog::STYLE_UTILITY
        )
        @dialog.set_file(File.join(__dir__, 'ui', 'agent_bar.html'))
        @dialog.add_action_callback('action') { |_ctx, name, value| on_action(name.to_s, value.to_s) }
        @dialog.set_on_closed { stop_timer }
        @ready = false
        @pending = nil
      end

      def visible?
        @dialog.visible?
      end

      def show
        @dialog.show unless @dialog.visible?
        start_timer
      end

      def close
        stop_timer
        @dialog.close if @dialog.visible?
      end

      def update(view)
        json = JSON.generate(view)
        if @ready
          @dialog.execute_script("render(#{json})")
        else
          @pending = json
        end
      end

      private

      def start_timer
        return if @timer

        @timer = UI.start_timer(1.0, true) do
          next unless @dialog.visible?

          update(AgentCursors.snapshot) if AgentCursors.feed.any? || AgentCursors.snapshot['agents'].any?
        end
      end

      def stop_timer
        UI.stop_timer(@timer) if @timer
        @timer = nil
      end

      def on_action(name, value)
        case name
        when 'ready'
          @ready = true
          update(AgentCursors.snapshot)
        when 'show_on_model' then AgentCursors.set_option('show_on_model', value == 'true')
        when 'follow' then AgentCursors.set_option('follow', value == 'true')
        when 'pause' then AgentCursors.set_paused(value == 'true')
        when 'select' then AgentCursors.select_touched
        when 'replay' then AgentCursors.replay
        when 'clear' then AgentCursors.clear
        end
      rescue StandardError => e
        Log.error("agent bar #{name}: #{e.message}")
      end
    end

    # "Show on model": a box in the agent's colour round what the last steps created or changed, with the agent's name.
    # SketchUp 2023+ (Sketchup::Overlay); older versions keep the bar only.
    if defined?(Sketchup::Overlay)
      class AgentOverlay < Sketchup::Overlay
        MAX_STEPS = 8

        def initialize
          super('t3lab.agent_cursors', 'T3Lab Agent Cursors', description: 'What AI apps changed through T3Lab MCP')
          @boxes = []
        end

        def update
          @boxes = []
          if AgentCursors.enabled && AgentCursors.show_on_model
            model = Sketchup.active_model
            AgentCursors.feed.select { |s| s.state == :ok && s.changed > 0 }.first(MAX_STEPS).each do |s|
              ents = (s.created + s.modified).map { |id| Tools.find(model, id) }.compact
              next if ents.empty?

              bb = Geom::BoundingBox.new
              ents.each { |e| bb.add(e.bounds) if e.respond_to?(:bounds) }
              next if bb.empty?

              color = (s.created.any? ? T3Style::ACTIONS['create'] : T3Style::ACTIONS['modify'])
              @boxes << [bb, Sketchup::Color.new(color), AgentCursors.label(s.agent)]
            end
          end
          Sketchup.active_model.active_view.invalidate
        rescue StandardError => e
          Log.error("overlay: #{e.message}")
        end

        def draw(view)
          @boxes.each do |bb, color, label|
            c = (0..7).map { |i| bb.corner(i) }
            edges = [[0, 1], [1, 3], [3, 2], [2, 0], [4, 5], [5, 7], [7, 6], [6, 4], [0, 4], [1, 5], [2, 6], [3, 7]]
            view.line_width = 2
            view.drawing_color = color
            view.draw(GL_LINES, edges.flat_map { |a, b| [c[a], c[b]] })
            pt = view.screen_coords(c[6])
            view.draw_text(pt, " #{label} ", color: color, size: 11, bold: true)
          end
        end
      end
    end
  end
end
