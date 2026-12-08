require 'json'
require 'socket'

# TCP 127.0.0.1:48920-48928, one JSON object per line each way (the same wire as T3Lab Revit / CAD MCP):
#   {"id": 1, "method": "health" | "tools/list" | "tools/call", "params": {...}, "auth": "<token>"}
#   {"id": 1, "result": {...}} or {"id": 1, "error": {"code", "message"}}
# Wire protocol 1 (wire_auth.rb): "auth" is the token of %APPDATA%/T3LabSketchUp/auth_token; without it health says only
# who we are and every other method is refused (error_code unauthorized), so another program on this PC cannot run tools.
# SketchUp runs Ruby on its UI thread and starves Ruby threads while idle, so there are none: a UI timer pumps
# non-blocking sockets (accept, read, run the next call in the Conductor's order). Every tool runs on that thread.
module T3Lab
  module SketchUpMCP
    class Server
      PORT_MIN = 48920
      PORT_MAX = 48928
      PUMP_S = 0.05
      RUN_BUDGET_S = 0.5     # calls run back to back for at most this long per pump, then SketchUp redraws

      Client = Struct.new(:sock, :buffer, :closed)

      attr_reader :port, :calls, :conductor

      def initialize(host)
        @host = host
        @clients = []
        @calls = 0
        @conductor = Conductor.new
        @in_pump = false
      end

      def self.port_range
        r = ENV['T3LABSKETCHUP_PORT_RANGE'].to_s.split('-').map(&:to_i)
        r.length == 2 && r[0] > 0 ? (r[0]..r[1]) : (PORT_MIN..PORT_MAX)
      end

      def running?
        !@server.nil?
      end

      def start
        return @port if @server

        self.class.port_range.each do |p|
          begin
            @server = TCPServer.new('127.0.0.1', p)
            @port = p
            break
          rescue Errno::EADDRINUSE, Errno::EACCES
            next
          end
        end
        raise "No free port in #{self.class.port_range} (9 SketchUp windows with T3Lab MCP?)" unless @server

        WireAuth.token   # the token file exists before anyone connects
        @timer = @host.every(PUMP_S) { pump }
        Log.info("listening on 127.0.0.1:#{@port}")
        @port
      end

      def stop
        @host.cancel(@timer) if @timer
        @timer = nil
        @clients.each { |c| close(c) }
        @clients.clear
        @server.close if @server
        @server = nil
      rescue IOError, SystemCallError
        @server = nil
      end

      # ------------------------------------------------------------------ the pump (UI thread)

      def pump
        return if @in_pump || @server.nil?

        @in_pump = true
        begin
          accept
          read_all
          @conductor.expired.each { |w| w.job.call(:busy) }
          started = now
          while (w = @conductor.take)
            begin
              w.job.call(:run)
            ensure
              @conductor.release
            end
            break if now - started > RUN_BUDGET_S

            read_all   # a person's call that arrived meanwhile goes first
          end
          @clients.reject!(&:closed)
        rescue StandardError => e
          Log.error("pump: #{e.class}: #{e.message}")
        ensure
          @in_pump = false
        end
      end

      def accept
        loop do
          sock = @server.accept_nonblock
          @clients << Client.new(sock, +'', false)
        end
      rescue IO::WaitReadable, Errno::EINTR
        nil
      end

      def read_all
        @clients.each do |c|
          next if c.closed

          loop do
            chunk = c.sock.read_nonblock(65_536)
            c.buffer << chunk
          end
        rescue IO::WaitReadable
          nil
        rescue EOFError, IOError, SystemCallError
          close(c)
        ensure
          while !c.closed && (i = c.buffer.index("\n"))
            line = c.buffer.slice!(0..i).strip
            handle(c, line) unless line.empty?
          end
        end
      end

      def close(c)
        c.closed = true
        c.sock.close
      rescue IOError, SystemCallError
        nil
      end

      def send_line(c, obj)
        return if c.closed

        c.sock.write(JSON.generate(obj) + "\n")
      rescue IOError, SystemCallError
        close(c)
      end

      # ------------------------------------------------------------------ requests

      def handle(c, line)
        req = JSON.parse(line.force_encoding('UTF-8'))
        id = req['id']
        params = req['params'] || {}
        unless WireAuth.authorized?(req['auth'])
          if req['method'] == 'health'
            send_line(c, 'id' => id, 'result' => {
                        'app' => 'T3LabSketchUp', 'version' => VERSION, 'pid' => Process.pid, 'port' => @port,
                        'protocol' => WireAuth::PROTOCOL, 'auth_required' => true, 'authorized' => false
                      })
          else
            send_line(c, 'id' => id, 'error' => { 'code' => WireAuth::UNAUTHORIZED, 'error_code' => 'unauthorized',
                                                  'message' => 'Missing or wrong auth token (%APPDATA%\\T3LabSketchUp\\auth_token). Nothing was run.' })
          end
          return
        end
        case req['method']
        when 'health' then send_line(c, 'id' => id, 'result' => health)
        when 'tools/list' then send_line(c, 'id' => id, 'result' => { 'tools' => Registry.list })
        when 'tools/call' then queue_call(c, id, params)
        else send_line(c, 'id' => id, 'error' => { 'code' => -32_601, 'message' => "Method not found: #{req['method']}" })
        end
      rescue JSON::ParserError
        send_line(c, 'id' => nil, 'error' => { 'code' => -32_700, 'message' => 'Parse error' })
      end

      def health
        model = @host.model
        {
          'app' => 'T3LabSketchUp', 'version' => VERSION, 'pid' => Process.pid, 'port' => @port,
          'sketchup' => @host.version, 'active_document' => model ? Tools.model_name(model) : nil,
          'calls' => @calls, 'queue' => { 'busy' => @conductor.busy?, 'waiting' => @conductor.waiting },
          'agent_cursors' => AgentCursors.enabled,
          'protocol' => WireAuth::PROTOCOL, 'auth_required' => true, 'authorized' => true,
          # optional features: "dry_run" = review before apply on the tools listed here (docs/review-before-apply.md)
          'capabilities' => [Preview::CAPABILITY],
          'preview' => { 'token_ttl_s' => Preview.tokens.ttl.to_i, 'tools' => Registry.preview_tools }
        }
      end

      def queue_call(c, id, params)
        name = params['name'].to_s
        client = AgentCursors.client_key(params['client'])
        step = AgentCursors.begin_step(name, params['arguments'] || {}, client)
        wait_s = (params['queue_wait_s'] || 45).to_f
        # the bridge's send time (same PC): a request read late, after a long tool, keeps its deadline
        wait_s -= [Time.now.to_f - params['sent_at'].to_f, 0].max if params['sent_at'].is_a?(Numeric)
        waiter = nil
        waiter = @conductor.enqueue(client, name, params['lane'] || 'person', wait_s, lambda do |what|
          if what == :busy
            result = busy(step, waiter)
            AgentCursors.end_step(step, false, 'SketchUp busy', busy: true)
          else
            AgentCursors.granted(step)
            result = run(name, params['arguments'] || {}, step)
          end
          send_line(c, 'id' => id, 'result' => result)
        end)
        AgentCursors.queued(step, @conductor.ahead(waiter), @conductor.holder && @conductor.holder.agent)
      end

      def busy(step, waiter)
        h = @conductor.holder || @conductor.last_holder
        body = {
          'error_code' => 'sketchup_busy', 'retryable' => true, 'nothing_ran' => true, 'retry_after_s' => 5,
          'ahead' => waiter ? @conductor.ahead(waiter) : 0,
          'message' => 'SketchUp is busy with another AI call. Nothing was run; do other work and retry.'
        }
        body['running'] = { 'agent' => AgentCursors.label(h.agent), 'tool' => h.tool, 'running_s' => (now - h.since).round(1) } if h
        step.error = body['message']
        Tools.json_result(body, true)
      end

      # One tool call on the UI thread: a write is one undo step (start_operation / commit, abort on error).
      def run(name, args, step)
        @calls += 1
        tool = Registry.get(name)
        unless tool
          AgentCursors.end_step(step, false, 'Unknown tool')
          return Tools.text_result("Unknown tool #{name}. tools/list shows them.", true)
        end
        unsupported = preview_unsupported(tool, args)
        if unsupported
          AgentCursors.end_step(step, false, 'dry_run_unsupported', refused: true)
          return unsupported
        end
        dry_run, token = tool.preview ? Preview.take_switches(args) : [false, nil]
        # a preview changes nothing, so it is allowed while the user paused AI changes
        if tool.kind == :write && !dry_run && AgentCursors.paused && name != AgentCursors::CONTROL_TOOL
          AgentCursors.end_step(step, false, 'Paused by the user', refused: true)
          return Tools.json_result({ 'error_code' => 'paused_by_user', 'message' => AgentCursors::PAUSED_MESSAGE,
                                     'retryable' => true, 'nothing_ran' => true,
                                     'hint' => 'Read-only tools still work. Ask the user to press Resume on the Agent Cursors bar.' }, true)
        end
        model = @host.model
        return run_preview(tool, args, step, model, dry_run, token) if (dry_run || token) && model

        ctx = Context.new(step, @host)
        operation = tool.kind == :write && model && !tool.name.start_with?('t3lab_') && tool.name != AgentCursors::CONTROL_TOOL
        model.start_operation("T3Lab: #{tool.title}", true) if operation
        begin
          out = tool.handler.call(args, ctx)
          model.commit_operation if operation
        rescue StandardError => e
          model.abort_operation if operation
          msg = e.is_a?(ToolError) ? e.message : "#{e.class}: #{e.message}"
          Log.error("#{name}: #{msg}") unless e.is_a?(ToolError)
          AgentCursors.end_step(step, false, msg, ctx: ctx)
          return Tools.text_result(msg, true)
        end
        AgentCursors.end_step(step, true, nil, ctx: ctx)
        out.is_a?(Array) ? { 'content' => out } : Tools.json_result(out)
      end

      # dry_run or preview_token on a write tool without review before apply: refused before anything runs, so a client
      # that meant "preview" never changes the model by mistake.
      def preview_unsupported(tool, args)
        return nil if tool.preview || tool.kind == :read || !Preview.asked?(args)

        which = args[Preview::TOKEN].to_s.empty? ? 'dry_run' : 'preview_token'
        Tools.json_result({ 'error_code' => 'dry_run_unsupported', 'retryable' => false, 'nothing_ran' => true,
                            'message' => "#{tool.name} has no review before apply (#{which} is not one of its arguments). Nothing was run.",
                            'hint' => 'Call it without dry_run / preview_token after the user agreed to the change.' }, true)
      end

      def run_preview(tool, args, step, model, dry_run, token)
        ctx = Context.new(step, @host, preview: dry_run)
        step.caption = "#{step.caption} · preview" if dry_run && step.respond_to?(:caption=)
        body = dry_run ? Preview.dry_run(model, tool, args, ctx) : Preview.apply(model, tool, args, token, ctx)
        AgentCursors.end_step(step, true, nil, ctx: dry_run ? nil : ctx)
        Tools.json_result(body)
      rescue Preview::Stale => e
        AgentCursors.end_step(step, false, "stale preview: #{e.reason}", refused: true)
        Tools.json_result({ 'error_code' => 'stale_preview', 'reason' => e.reason, 'message' => e.message,
                            'retryable' => true, 'nothing_ran' => true,
                            'hint' => 'Call the tool again with dry_run=true, show the new changes, then apply with the new preview_token.' }, true)
      rescue StandardError => e
        msg = e.is_a?(ToolError) ? e.message : "#{e.class}: #{e.message}"
        Log.error("#{tool.name}: #{msg}") unless e.is_a?(ToolError)
        AgentCursors.end_step(step, false, msg, ctx: ctx)
        Tools.text_result(msg, true)
      end

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end

    # What a running tool reports for the Agent Cursors bar: entities it created / changed / deleted, files it used.
    # A preview's context keeps its ids to itself: what a dry run made is undone, so the bar never shows it.
    class Context
      attr_reader :step, :host, :created_ids, :modified_ids

      def initialize(step, host, preview: false)
        @step = step
        @host = host
        @preview = preview
        @created_ids = []
        @modified_ids = []
      end

      def created(ents)
        Array(ents).each do |e|
          next unless e.respond_to?(:persistent_id)

          @created_ids << e.persistent_id
          @step.created << e.persistent_id unless @preview
        end
      end

      def modified(ents)
        Array(ents).each do |e|
          next unless e.respond_to?(:persistent_id)

          @modified_ids << e.persistent_id
          @step.modified << e.persistent_id unless @preview
        end
      end

      def deleted(count)
        @step.deleted += count unless @preview
      end

      # A file the call read or wrote; background = not the model open in the window.
      def file(path, background: true)
        @step.files << [path.to_s, background] unless path.to_s.empty?
      end
    end

    module Log
      def self.file
        dir = File.join(ENV['APPDATA'] || Dir.home, 'T3LabSketchUp')
        Dir.mkdir(dir) unless Dir.exist?(dir)
        File.join(dir, 'addin.log')
      rescue SystemCallError
        nil
      end

      def self.write(level, msg)
        path = file
        return unless path

        File.open(path, 'a:UTF-8') { |f| f.puts("#{Time.now.strftime('%Y-%m-%d %H:%M:%S')} #{level} #{msg}") }
      rescue SystemCallError, IOError
        nil
      end

      def self.info(msg)
        write('INFO', msg)
      end

      def self.error(msg)
        write('ERROR', msg)
      end
    end
  end
end
