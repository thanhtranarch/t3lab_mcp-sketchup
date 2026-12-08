require 'json'
require 'digest'
require 'securerandom'

# Review before apply (docs/review-before-apply.md; the contract of T3Lab Revit MCP's Preview.cs / PreviewTokens.cs).
#
# dry_run: true      the call runs inside start_operation("T3Lab: <title> (preview)") and is then undone with
#                    abort_operation, so SketchUp's own checks happen; the answer is the tool's result plus the change
#                    list, can_apply and a single-use preview_token (preview_fidelity "executed").
# preview_token: ... the same tool and arguments run once, as one undo step ("T3Lab: <title>"), only while the token is
#                    live and nothing it covers changed; the answer adds applied_preview, undo_name and verify.
#
# A preview tool must not start its own operation: operations do not nest, and a second start_operation would close
# the preview's operation, so abort_operation could not undo it.
module T3Lab
  module SketchUpMCP
    module Preview
      CAPABILITY = 'dry_run'.freeze
      DRY_RUN = 'dry_run'.freeze
      TOKEN = 'preview_token'.freeze
      # Not covered by the token: the preview switches, the bridge's instance pin, the (unused) model pin.
      IGNORED = %w[dry_run preview_token sketchup_port sketchup_model].freeze
      TTL_S = 900
      MAX_ROWS = 5000
      MAX_MISMATCHED = 200
      MM_FIELDS = %w[position bounds_min bounds_max].freeze

      DRY_RUN_DESCRIPTION =
        'Preview only: run the change, undo it (nothing stays in the model or the Undo list) and return changes ' \
        '[{id, category, name, field, before, after}], warnings, errors, can_apply and a preview_token'.freeze
      TOKEN_DESCRIPTION =
        'Apply exactly what a dry run previewed: the preview_token it returned, with the same arguments. Refused ' \
        '(stale_preview, nothing changed) when the model changed since the preview'.freeze

      # A refused preview_token: nothing ran. reason = the words of T3Lab Revit MCP (PreviewTokens.Reason).
      class Stale < StandardError
        attr_reader :reason

        def initialize(reason, message)
          @reason = reason
          super(message)
        end
      end

      # ------------------------------------------------------------------ canonical arguments

      module ArgsHash
        module_function

        # SHA-256 (hex) of the canonical JSON of the arguments without IGNORED.
        def of(args)
          Digest::SHA256.hexdigest(canonical(args))
        end

        # Keys lower-cased and sorted, nulls left out, numbers in one spelling (1 and 1.0 match; "1" stays text).
        def canonical(args)
          top = {}
          (args || {}).each { |k, v| top[k] = v unless IGNORED.include?(k.to_s.downcase) }
          write(top)
        end

        def write(v)
          case v
          when nil then 'null'
          when true then 'true'
          when false then 'false'
          when String then JSON.generate(v)
          when Hash
            pairs = v.reject { |_, x| x.nil? }.map { |k, x| [k.to_s.downcase, x] }.sort_by(&:first)
            '{' + pairs.map { |k, x| JSON.generate(k) + ':' + write(x) }.join(',') + '}'
          when Array then '[' + v.map { |x| write(x) }.join(',') + ']'
          when Integer then v.to_s
          when Float
            return JSON.generate(v.to_s) unless v.finite?

            v == v.to_i ? v.to_i.to_s : v.to_s
          when Numeric then write(v.to_f)
          else JSON.generate(v.to_s)
          end
        end
      end

      # ------------------------------------------------------------------ model state

      # The change counter of each model, fed by a ModelObserver (every commit, undo and redo, by anyone). A model
      # opened or created again gets a new generation, so a token never outlives a reopen.
      class DocStates
        def initialize
          @docs = {}
          @quiet = 0
        end

        def current(key)
          s = get(key)
          "#{s[0]}:#{s[1]}"
        end

        def changed(key)
          get(key)[1] += 1 if @quiet.zero?
        end

        def forget(key)
          @docs.delete(key.to_s.downcase)
        end

        # Our own preview's abort is not a change (in case SketchUp reports it as an undo).
        def quietly
          @quiet += 1
          yield
        ensure
          @quiet -= 1
        end

        private

        def get(key)
          @docs[key.to_s.downcase] ||= [SecureRandom.hex(8), 0]
        end
      end

      # ------------------------------------------------------------------ tokens

      Ticket = Struct.new(:token, :tool, :args_hash, :doc_key, :doc_state, :expires, :rows, :befores, :ids, :coll_keys,
                          :fingerprint, :created)

      # Opaque ("pv1:" + 64 hex, random), single use, 15 minutes, in this process's memory only.
      class Tokens
        PREFIX = 'pv1:'.freeze
        CAPACITY = 200

        attr_reader :ttl

        def initialize(ttl: TTL_S, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
          @ttl = ttl
          @clock = clock
          @live = {}
          @spent = {}
        end

        def count
          @live.length
        end

        def issue(ticket)
          sweep
          @live.delete(@live.keys.first) while @live.length >= CAPACITY
          ticket.token = PREFIX + SecureRandom.hex(32)
          ticket.expires = @clock.call + @ttl
          @live[ticket.token] = ticket
          ticket
        end

        # [reason or nil, ticket]. The token is spent whatever the outcome: a refused apply needs a new dry run.
        def redeem(token, tool, args_hash, doc_key, doc_state)
          t = @live.delete(token.to_s)
          return [@spent[token.to_s] || 'unknown_token', nil] unless t

          spend(t.token, 'already_used')
          return ['expired', t] if @clock.call > t.expires
          return ['other_tool', t] unless t.tool == tool
          return ['other_document', t] unless t.doc_key.casecmp?(doc_key.to_s)
          return ['arguments_changed', t] unless t.args_hash == args_hash
          return ['model_changed', t] unless t.doc_state == doc_state

          [nil, t]
        end

        def forget_document(doc_key)
          @live.select { |_, t| t.doc_key.casecmp?(doc_key.to_s) }.each_key do |k|
            @live.delete(k)
            spend(k, 'model_changed')
          end
        end

        private

        def sweep
          now = @clock.call
          @live.select { |_, t| now > t.expires }.each_key do |k|
            @live.delete(k)
            spend(k, 'expired')
          end
        end

        def spend(token, why)
          @spent[token] ||= why
          @spent.delete(@spent.keys.first) while @spent.length > CAPACITY * 4
        end
      end

      class << self
        def tokens
          @tokens ||= Tokens.new
        end

        def states
          @states ||= DocStates.new
        end

        def reset!
          @tokens = Tokens.new
          @states = DocStates.new
        end

        # ---------------------------------------------------------------- observers (main.rb, tests)

        def model_changed(model)
          states.changed(doc_key(model)) if model
        end

        def model_opened(model)
          return unless model

          states.forget(doc_key(model))
          tokens.forget_document(doc_key(model))
        end

        # Path of the model, or title + process while it was never saved.
        def doc_key(model)
          path = model.path.to_s
          path.empty? ? "unsaved:#{model.title}:#{Process.pid}" : path
        end

        # ---------------------------------------------------------------- the switches

        # [dry_run, token] of a call to a preview tool, both taken out of args (they are never the tool's).
        def take_switches(args)
          dry = args.delete(DRY_RUN)
          token = args.delete(TOKEN)
          dry = dry == true || dry.to_s.casecmp?('true')
          [dry, dry ? nil : (token.to_s.empty? ? nil : token.to_s)]
        end

        def asked?(args)
          v = args[DRY_RUN]
          (v == true || v.to_s.casecmp?('true')) || !args[TOKEN].to_s.empty?
        end

        # ---------------------------------------------------------------- dry run

        def dry_run(model, tool, args, ctx)
          key = doc_key(model)
          args_hash = ArgsHash.of(args)
          ids = target_ids(args)
          pre = read_entities(model, ids)
          coll_before = collections(model)
          out = nil
          error = nil
          after = {}
          coll_after = {}
          states.quietly do
            model.start_operation("T3Lab: #{tool.title} (preview)", true)
            begin
              out = tool.handler.call(args, ctx)
              after = read_entities(model, (ids + ctx.created_ids + ctx.modified_ids).uniq)
              coll_after = collections(model)
            rescue StandardError => e
              error = e.is_a?(ToolError) ? e.message : "#{e.class}: #{e.message}"
            ensure
              model.abort_operation
            end
          end

          warnings = []
          errors = []
          rows = []
          befores = pre.dup
          (ctx.created_ids + ctx.modified_ids).uniq.each { |id| befores[id] = live_state(model, id) unless befores.key?(id) }
          if error
            errors << { 'id' => nil, 'message' => error }
          else
            after.each { |id, a| rows.concat(diff(id.to_s, befores[id], a)) }
            (coll_before.keys | coll_after.keys).each { |k| rows.concat(diff(k, coll_before[k], coll_after[k])) }
          end
          # what the abort left: every entity named in the call and every tag / material / component as before
          back = read_entities(model, pre.keys)
          if back != pre || collections(model) != coll_before
            warnings << { 'message' => 'SketchUp did not undo all of the preview. Check the model (Edit > Undo) before applying.' }
            errors << { 'id' => nil, 'message' => 'preview not fully undone' }
          end

          touched_ids = befores.keys - (ctx.created_ids - pre.keys)
          coll_keys = rows.map { |r| r['id'] }.select { |i| i.include?(':') }.uniq
          can_apply = errors.empty?
          ticket = nil
          if can_apply
            ticket = tokens.issue(Ticket.new(nil, tool.name, args_hash, key, states.current(key), nil, rows, befores, touched_ids,
                                             coll_keys, fingerprint(model, key, touched_ids, coll_keys),
                                             rows.count { |r| r['field'] == 'exists' && r['after'] == true && !r['id'].include?(':') }))
          end
          body = out.is_a?(Hash) ? out.dup : {}
          body.merge(
            'dry_run' => true, 'tool' => tool.name, 'document' => Tools.model_name(model),
            'changes' => rows.first(MAX_ROWS), 'changes_total' => rows.length, 'warnings' => warnings, 'errors' => errors,
            'effects' => effects(rows), 'can_apply' => can_apply, 'preview_token' => ticket && ticket.token,
            'expires_in_s' => can_apply ? tokens.ttl.to_i : nil, 'preview_fidelity' => 'executed',
            'undo_name' => "T3Lab: #{tool.title}",
            'note' => 'Nothing was changed: SketchUp ran the call and undid it. Ids of created entities are provisional.'
          )
        end

        # ---------------------------------------------------------------- apply

        # Redeems the token, then runs the call once as one undo step. Raises Stale (nothing ran) on any mismatch.
        def apply(model, tool, args, token, ctx)
          key = doc_key(model)
          reason, ticket = tokens.redeem(token, tool.name, ArgsHash.of(args), key, states.current(key))
          reason = 'model_changed' if reason.nil? && fingerprint(model, key, ticket.ids, ticket.coll_keys) != ticket.fingerprint
          raise Stale.new(reason, stale_message(reason, model, tool)) if reason

          ids = target_ids(args)
          pre = read_entities(model, ids)
          coll_before = collections(model)
          model.start_operation("T3Lab: #{tool.title}", true)
          begin
            out = tool.handler.call(args, ctx)
            model.commit_operation
          rescue StandardError
            model.abort_operation
            raise
          end
          after = read_entities(model, (ids + ctx.created_ids + ctx.modified_ids).uniq)
          coll_after = collections(model)
          rows = []
          after.each { |id, a| rows.concat(diff(id.to_s, pre.key?(id) ? pre[id] : ticket.befores[id], a)) }
          (coll_before.keys | coll_after.keys).each { |k| rows.concat(diff(k, coll_before[k], coll_after[k])) }
          body = out.is_a?(Hash) ? out.dup : {}
          body.merge(
            'applied_preview' => true, 'tool' => tool.name, 'document' => Tools.model_name(model),
            'changes' => rows.first(MAX_ROWS), 'changes_total' => rows.length, 'warnings' => [], 'errors' => [],
            'effects' => effects(rows), 'undo_name' => "T3Lab: #{tool.title}",
            'verify' => verify(model, ticket, ctx.created_ids.length)
          )
        end

        def stale_message(reason, model, tool)
          why = {
            'unknown_token' => 'the preview_token is not one this SketchUp issued (or SketchUp restarted since)',
            'already_used' => 'the preview_token was already used',
            'expired' => "the preview is older than #{TTL_S / 60} minutes",
            'other_tool' => "the preview was of another tool, not #{tool.name}",
            'other_document' => 'the preview was of another model',
            'arguments_changed' => 'the arguments differ from the preview',
            'model_changed' => "'#{Tools.model_name(model)}' changed since the preview"
          }[reason] || reason
          "Not applied: #{why}. Nothing was changed."
        end

        # Every previewed row read again after the apply (created entities: by count, their ids are new).
        def verify(model, ticket, created_now)
          checked = 0
          mismatched = []
          coll = nil
          ticket.rows.each do |r|
            id = r['id']
            next if r['field'] == 'exists' && r['after'] == true && !id.include?(':')

            if id.include?(':')
              coll ||= collections(model)
              state = coll[id]
            else
              state = live_state(model, id.to_i)
            end
            actual = r['field'] == 'exists' ? !state.nil? : (state && state[r['field']])
            checked += 1
            next if actual == r['after']

            mismatched << { 'id' => id, 'field' => r['field'], 'expected' => r['after'], 'actual' => actual } if mismatched.length < MAX_MISMATCHED
          end
          if ticket.created.positive?
            checked += 1
            mismatched << { 'id' => nil, 'field' => 'exists', 'expected' => ticket.created, 'actual' => created_now } unless created_now == ticket.created
          end
          outcome = checked.zero? ? 'not_checked' : (mismatched.empty? ? 'verified' : 'partial')
          { 'checked' => checked, 'matched' => checked - mismatched.length, 'mismatched' => mismatched, 'outcome' => outcome }
        end

        # ---------------------------------------------------------------- reading the model

        # Persistent ids the call names: ids, id, items[].id.
        def target_ids(args)
          out = []
          out.concat(Array(args['ids'])) if args['ids'].is_a?(Array)
          out << args['id'] if args['id']
          Array(args['items']).each { |it| out << it['id'] if it.is_a?(Hash) && it['id'] } if args['items'].is_a?(Array)
          out.map { |i| Integer(i) rescue nil }.compact.uniq
        end

        def read_entities(model, ids)
          ids.each_with_object({}) { |id, h| h[id] = live_state(model, id) }
        end

        def live_state(model, id)
          e = Tools.find(model, id)
          e ? entity_state(e) : nil
        end

        # What a tool can change on an entity, in tool units.
        def entity_state(e)
          h = { 'type' => Tools.type_of(e) }
          label = e.respond_to?(:name) ? e.name.to_s : ''
          label = e.definition.name.to_s if label.empty? && e.respond_to?(:definition)
          h['name'] = label
          h['tag'] = e.layer ? e.layer.name : nil if e.respond_to?(:layer)
          h['material'] = e.material ? e.material.display_name : nil if e.respond_to?(:material)
          h['hidden'] = e.hidden? if e.respond_to?(:hidden?)
          h['locked'] = e.locked? if e.respond_to?(:locked?)
          h['text'] = e.text.to_s if e.respond_to?(:text) && (e.is_a?(Sketchup::Text) || e.is_a?(Sketchup::Dimension))
          h['position'] = Tools.out_pt(e.transformation.origin) if e.respond_to?(:transformation)
          if e.respond_to?(:bounds)
            bb = e.bounds
            h['bounds_min'] = Tools.out_pt(bb.min)
            h['bounds_max'] = Tools.out_pt(bb.max)
          end
          dicts = e.respond_to?(:attribute_dictionaries) ? e.attribute_dictionaries : nil
          (dicts || []).each do |d|
            d.each_pair { |k, v| h["attribute:#{d.name}/#{k}"] = scalar(v) }
          end
          h
        end

        # Tags, materials and component definitions by name: what create_tag, create_material, manage_* and
        # purge_unused change.
        def collections(model)
          out = {}
          model.layers.each { |l| out["tag:#{l.name}"] = { 'color' => hex(l.color), 'visible' => l.visible? } }
          model.materials.each do |m|
            out["material:#{m.name}"] = { 'color' => hex(m.color), 'alpha' => m.alpha.to_f.round(4),
                                          'texture' => m.texture ? File.basename(m.texture.filename.to_s) : nil }
          end
          model.definitions.each do |d|
            next if d.group? || d.image?

            out["component:#{d.name}"] = { 'instances' => d.instances.length }
          end
          out
        end

        def diff(id, before, after)
          return [] if before.nil? && after.nil?

          cat, name = label(id, before || after)
          base = { 'id' => id, 'category' => cat, 'name' => name }
          return [base.merge('field' => 'exists', 'before' => false, 'after' => true)] if before.nil?
          return [base.merge('field' => 'exists', 'before' => true, 'after' => false)] if after.nil?

          (before.keys | after.keys).reject { |k| k == 'type' || before[k] == after[k] }.map do |k|
            row = base.merge('field' => k, 'before' => before[k], 'after' => after[k])
            row['unit'] = 'mm' if MM_FIELDS.include?(k)
            row
          end
        end

        def label(id, state)
          return [id.split(':', 2)[0], id.split(':', 2)[1]] if id.include?(':')

          [state['type'], state['name']]
        end

        def effects(rows)
          created = rows.count { |r| r['field'] == 'exists' && r['after'] == true }
          deleted = rows.count { |r| r['field'] == 'exists' && r['after'] == false }
          modified = rows.reject { |r| r['field'] == 'exists' }.map { |r| r['id'] }.uniq.length
          { 'created' => created, 'modified' => modified, 'deleted' => deleted }
        end

        # SHA-256 of the touched entities' and names' current values plus the model key: equal at apply = untouched.
        def fingerprint(model, key, ids, coll_keys)
          coll = coll_keys.empty? ? {} : collections(model)
          Digest::SHA256.hexdigest(JSON.generate([key.to_s.downcase, ids.sort.map { |i| [i, live_state(model, i)] },
                                                  coll_keys.sort.map { |k| [k, coll[k]] }]))
        end

        def scalar(v)
          v.is_a?(Numeric) || v.is_a?(String) || v == true || v == false || v.nil? ? v : v.to_s
        end

        def hex(color)
          return nil unless color

          r, g, b = color.to_a
          format('#%02X%02X%02X', r.to_i, g.to_i, b.to_i)
        end
      end
    end
  end
end
