require 'json'

# Agent Cursors for SketchUp: a live view of what each AI app does in the model through MCP (after the T3Lab pyRevit
# feature of the same name and T3Lab Revit / CAD MCP). The bar (AgentBar, an HtmlDialog) lists each agent, its goal and
# tasks (t3lab_narrate), what runs now, every recent step (FEED_SIZE, scrolls) and every file the agents worked in
# (FILES_MAX, scrolls; files used outside the open model are marked background). "Show on model" draws a box per change
# in the agent's colour (SketchUp 2023+ overlay). Off by default; the toolbar button or Extensions > T3Lab MCP turns it on.
# Everything runs on SketchUp's UI thread (the server pump), so no locks.
module T3Lab
  module SketchUpMCP
    module AgentCursors
      NARRATE_TOOL = 't3lab_narrate'.freeze
      CONTROL_TOOL = 'agent_cursors'.freeze
      PLAN_MAX = 8
      TASK_MAX = 60
      GOAL_MAX = 90
      THINK_S = 20.0
      QUIET_MINUTES = 5
      PAUSED_MESSAGE = 'The user paused AI changes on the T3Lab Agent Cursors bar. Nothing was changed.'.freeze

      Step = Struct.new(:agent, :tool, :caption, :action, :started, :seconds, :state, :error, :created, :modified,
                        :deleted, :files, :document, :queued, :ahead, :behind, :granted) do
        def changed
          created.length + modified.length + deleted
        end
      end
      Agent = Struct.new(:key, :name, :color, :goal, :tasks, :step, :plan_done, :current, :last_seen, :last_end, :calls, :changes)
      FileRow = Struct.new(:key, :name, :path, :background, :agents, :calls, :changes, :last)

      class << self
        attr_accessor :enabled, :paused, :show_on_model, :follow, :bar, :overlay, :host

        def reset
          @agents = {}
          @retired = {}
          @feed = []
          @files = {}
          @touched = Hash.new { |h, k| h[k] = [] }
          @paused = false
        end

        def feed
          @feed
        end

        def files
          @files.values
        end

        # ---------------------------------------------------------------- settings

        def settings_file
          dir = File.join(ENV['APPDATA'] || Dir.home, 'T3LabSketchUp')
          Dir.mkdir(dir) unless Dir.exist?(dir)
          File.join(dir, 'agent_cursors.json')
        end

        def load
          reset
          data = File.exist?(settings_file) ? JSON.parse(File.read(settings_file, encoding: 'UTF-8')) : {}
          @enabled = data['enabled'] == true
          @show_on_model = data['show_on_model'] == true
          @follow = data['follow'] == true
        rescue StandardError
          @enabled = false
        end

        def save
          File.write(settings_file, JSON.generate('enabled' => @enabled, 'show_on_model' => @show_on_model, 'follow' => @follow))
        rescue StandardError
          nil
        end

        def toggle
          set_enabled(!@enabled)
          @enabled ? 'on' : 'off'
        end

        def set_enabled(on)
          @enabled = on
          save
          if on
            refresh(true)
          else
            @bar&.close
            @overlay&.update
          end
        end

        def set_option(name, value)
          case name
          when 'show_on_model' then @show_on_model = value
          when 'follow' then @follow = value
          end
          save
          @overlay&.update
          refresh(false)
        end

        def set_paused(paused)
          @paused = paused
          refresh(true)
        end

        # ---------------------------------------------------------------- agents

        # "claude-desktop#1234": app name + the bridge's session, so two chats of one app are two agents.
        def client_key(raw)
          return 'ai' unless raw.is_a?(Hash)

          name = raw['name'].to_s.strip
          name = 'ai' if name.empty?
          session = raw['session'].to_s.strip
          session.empty? ? name : "#{name}##{session}"
        end

        def base_name(key)
          key.to_s.split('#').first || 'ai'
        end

        def label(key)
          a = @agents[key] || @retired[key]
          a ? a.name : T3Style.agent(base_name(key)).first
        end

        def agent_for(key)
          return @agents[key] if @agents[key]

          if (old = @retired.delete(key))
            @agents[key] = old
            return old
          end
          name, color = T3Style.agent(base_name(key))
          same = @agents.values.count { |a| a.name.start_with?(name) }
          name = "#{name} #{same + 1}" if same > 0
          color = T3Style.distinct(color, name, same + 1, @agents.values.map(&:color))
          @agents[key] = Agent.new(key, name, color, nil, [], 0, false, nil, Time.now, nil, 0, 0)
        end

        # Agents quiet for QUIET_MINUTES leave the cards (their steps stay in RECENT and FILES).
        def retire_quiet
          @agents.delete_if do |key, a|
            quiet = a.current.nil? && (Time.now - a.last_seen) > QUIET_MINUTES * 60
            @retired[key] = a if quiet
            quiet
          end
        end

        # ---------------------------------------------------------------- steps

        def begin_step(tool_name, args, client)
          tool = Registry.get(tool_name)
          a = agent_for(client)
          a.last_seen = Time.now
          step = Step.new(client, tool_name, caption(tool, tool_name, args), tool ? tool.action : 'read', Time.now, 0.0,
                          :running, nil, [], [], 0, [], nil, true, 0, nil, nil)
          a.current = step unless tool_name == NARRATE_TOOL
          step
        end

        def caption(tool, name, args)
          text = tool ? tool.title : name.to_s.tr('_', ' ').capitalize
          ids = args.is_a?(Hash) ? args['ids'] : nil
          text += " · #{ids.length} item#{ids.length == 1 ? '' : 's'}" if ids.is_a?(Array) && !ids.empty?
          text
        end

        def queued(step, ahead, behind)
          step.ahead = ahead
          step.behind = behind
          refresh(false) if @enabled && ahead > 0
        end

        def granted(step)
          step.queued = false
          step.granted = Time.now
          model = @host && @host.model
          step.document = model ? Tools.model_name(model) : nil
          refresh(false) if @enabled
        end

        def end_step(step, ok, error, ctx: nil, refused: false, busy: false)
          step.seconds = (Time.now - step.started).round(2)
          step.state = ok ? :ok : refused ? :refused : busy ? :busy : :failed
          step.error = error
          step.queued = false
          a = @agents[step.agent] || agent_for(step.agent)
          a.current = nil if a.current.equal?(step)
          return if step.tool == NARRATE_TOOL || step.tool == CONTROL_TOOL

          a.calls += 1
          a.changes += step.changed
          a.last_end = Time.now
          a.last_seen = Time.now
          @feed.unshift(step)
          @feed.pop while @feed.length > T3Style::FEED_SIZE
          note_files(step, a)
          if ok
            model = @host && @host.model
            key = model ? Tools.model_name(model) : ''
            @touched[key] |= (step.created + step.modified)
            @touched[key] = @touched[key].last(5000)
          end
          @overlay&.update
          zoom_to(step) if ok && @follow && @show_on_model && (step.created.any? || step.modified.any?)
          refresh(!@hinted)   # the first call of a session opens the bar; later ones never reopen a bar the user closed
          @hinted = true
        end

        # FILES: the open model each call ran in, plus every file a call read or wrote (export, import, component).
        def note_files(step, agent)
          rows = []
          rows << [step.document, false] if step.document
          rows.concat(step.files)
          rows.uniq.each do |path, background|
            key = path.to_s.downcase
            f = @files[key] ||= FileRow.new(key, File.basename(path.to_s), path.to_s, background, {}, 0, 0, Time.now)
            f.background &&= background
            f.agents[agent.name] = agent.color
            f.calls += 1
            f.changes += step.changed if step.document == path
            f.last = Time.now
          end
          return if @files.length <= T3Style::FILES_MAX

          @files.values.sort_by(&:last).first(@files.length - T3Style::FILES_MAX).each { |f| @files.delete(f.key) }
        end

        def narrate(client, goal, tasks, step_no, done)
          a = agent_for(client)
          a.goal = goal.to_s[0, GOAL_MAX] unless goal.to_s.empty?
          a.tasks = tasks.first(PLAN_MAX).map { |t| t.to_s[0, TASK_MAX] } if tasks.is_a?(Array) && !tasks.empty?
          a.step = step_no.to_i if step_no
          a.plan_done = done ? true : false
          a.last_seen = Time.now
          refresh(@enabled)
        end

        def clear
          @feed.clear
          @files.clear
          @touched.clear
          @agents.each_value do |a|
            a.goal = nil
            a.tasks = []
            a.step = 0
            a.plan_done = false
            a.calls = 0
            a.changes = 0
          end
          @retired.clear
          @overlay&.update
          refresh(false)
        end

        def touched_ids
          model = @host && @host.model
          model ? @touched[Tools.model_name(model)] : []
        end

        # ---------------------------------------------------------------- model glue

        def select_touched
          model = @host && @host.model
          return unless model

          ents = touched_ids.map { |id| Tools.find(model, id) }.compact
          model.selection.clear
          model.selection.add(ents) unless ents.empty?
          model.active_view.zoom(ents) unless ents.empty?
        end

        def zoom_to(step)
          model = @host && @host.model
          ents = (step.created + step.modified).map { |id| Tools.find(model, id) }.compact
          model.active_view.zoom(ents) unless ents.empty?
        rescue StandardError
          nil
        end

        # Show the last changes again, oldest first: select each step's entities and zoom, 1.2 s apart.
        def replay
          model = @host && @host.model
          return unless model

          steps = @feed.select { |s| s.state == :ok && (s.created.any? || s.modified.any?) }.first(12).reverse
          play = lambda do |i|
            next if i >= steps.length

            ents = (steps[i].created + steps[i].modified).map { |id| Tools.find(model, id) }.compact
            model.selection.clear
            model.selection.add(ents) unless ents.empty?
            model.active_view.zoom(ents) unless ents.empty?
            @host.once(1.2) { play.call(i + 1) }
          end
          play.call(0)
        end

        # ---------------------------------------------------------------- the bar

        def refresh(reveal)
          return unless @enabled

          retire_quiet
          if @bar.nil? || !@bar.visible?
            return unless reveal

            @bar ||= AgentBar.new
            @bar.show
          end
          @bar.update(snapshot)
        rescue StandardError => e
          Log.error("agent cursors bar: #{e.message}")
        end

        def state_of(a)
          return 'paused' if @paused
          if (cur = a.current)
            return 'queued' if cur.queued

            return 'working'
          end
          return 'thinking' if !a.plan_done && a.last_end && (Time.now - a.last_end) < THINK_S

          'idle'
        end

        def status_text(state, cur)
          case state
          when 'paused' then 'Paused'
          when 'queued' then cur.ahead > 0 ? "In line · #{cur.ahead} ahead" : 'In line · next'
          when 'working' then 'Working'
          when 'thinking' then 'Thinking'
          else 'Idle'
          end
        end

        def ago(t)
          s = Time.now - t
          return 'now' if s < 5
          return "#{s.to_i} s ago" if s < 60
          return "#{(s / 60).to_i} min ago" if s < 3600

          t.strftime('%H:%M')
        end

        # Plain data for the bar (and agent_cursors status).
        def snapshot
          agents = @agents.values.sort_by { |a| -a.last_seen.to_f }.map do |a|
            st = state_of(a)
            cur = a.current
            {
              'name' => a.name, 'color' => a.color, 'state' => st, 'status' => status_text(st, cur), 'goal' => a.goal,
              'tasks' => a.tasks, 'step' => a.step, 'plan_done' => a.plan_done, 'now' => cur && cur.caption,
              'now_action' => cur ? cur.action : nil, 'now_s' => cur ? (Time.now - (cur.granted || cur.started)).round(1) : 0,
              'calls' => a.calls, 'changes' => a.changes, 'last' => a.last_end ? ago(a.last_end) : nil
            }
          end
          feed = @feed.map do |s|
            {
              'agent' => label(s.agent), 'color' => (@agents[s.agent] || @retired[s.agent])&.color || T3Style::ACTIONS['read'],
              'caption' => s.caption, 'error' => s.error, 'action' => s.action, 'state' => s.state.to_s,
              'seconds' => s.seconds, 'ago' => ago(s.started + s.seconds), 'changed' => s.changed, 'file' => s.document
            }
          end
          files = @files.values.sort_by { |f| -f.last.to_f }.map do |f|
            { 'name' => f.name, 'path' => f.path, 'background' => f.background, 'calls' => f.calls, 'changes' => f.changes,
              'agents' => f.agents.map { |n, c| { 'name' => n, 'color' => c } }, 'ago' => ago(f.last) }
          end
          {
            'host' => 'SketchUp', 'dark' => false, 'paused' => @paused, 'show_on_model' => @show_on_model ? true : false,
            'follow' => @follow ? true : false, 'touched' => touched_ids.length,
            'overlay' => !@overlay.nil?, 'agents' => agents, 'feed' => feed, 'files' => files,
            'feed_shown' => T3Style::FEED_SHOWN, 'files_shown' => T3Style::FILES_SHOWN, 'agent_rows' => T3Style::AGENT_ROWS
          }
        end
      end

      reset
    end
  end
end
