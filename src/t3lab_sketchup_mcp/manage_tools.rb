# Rename / overwrite / delete for the model's named things (tags, materials, scenes, component definitions) and in-place
# entity edits (reverse faces, soften edges, text). Each call is one undo step (Server#run).
module T3Lab
  module SketchUpMCP
    module Tools
      R.add('manage_tags', 'Rename, recolour or delete tags',
            'Tags (layers). action=rename (name, new_name), set (name: color #RRGGBB, visible: overwrite), delete (names; ' \
            'their entities go to Untagged, or are erased with delete_entities=true). Untagged cannot be renamed or deleted.',
            kind: :write, preview: true,
            props: { 'action' => R.str('What to do', enum: %w[rename set delete]), 'name' => R.str('Tag'), 'new_name' => R.str('rename: new name'),
                     'names' => { 'type' => 'array', 'items' => { 'type' => 'string' }, 'description' => 'delete: tags' },
                     'color' => R.str('set: #RRGGBB'), 'visible' => R.bool('set: visible'),
                     'delete_entities' => R.bool('delete: erase the entities on them too') },
            required: ['action']) do |args, ctx|
        m = model!
        find = lambda do |n|
          l = m.layers[n.to_s]
          raise ToolError, "No tag '#{n}'. list_tags shows them." unless l
          raise ToolError, 'Untagged cannot be changed this way.' if l == m.layers[0]

          l
        end
        case args['action']
        when 'rename'
          l = find.call(args['name'])
          raise ToolError, "A tag '#{args['new_name']}' already exists." if m.layers[args['new_name'].to_s]

          old = l.name
          l.name = args['new_name'].to_s
          { 'renamed' => old, 'name' => l.name }
        when 'set'
          l = m.layers[args['name'].to_s] || raise(ToolError, "No tag '#{args['name']}'.")
          l.color = Sketchup::Color.new(args['color']) if args['color']
          l.visible = args['visible'] if args.key?('visible')
          { 'name' => l.name, 'visible' => l.visible?, 'color' => l.color.to_a.first(3) }
        when 'delete'
          names = Array(args['names'])
          raise ToolError, 'names is empty.' if names.empty?

          layers = names.map { |n| find.call(n) }
          on = m.entities.to_a + m.definitions.flat_map { |d| d.entities.to_a }
          moved = on.select { |e| e.respond_to?(:layer) && layers.include?(e.layer) }
          ctx.deleted(moved.length) if args['delete_entities']
          layers.each { |l| m.layers.remove(l, args['delete_entities'] ? true : false) }
          { 'deleted' => names, 'entities' => moved.length, 'entities_erased' => args['delete_entities'] ? true : false }
        else raise ToolError, "Unknown action #{args['action']}"
        end
      end

      R.add('manage_materials', 'Rename, replace or delete materials',
            'Materials. action=rename (name, new_name), replace (name -> with: every face / group / component painted with ' \
            'name gets with), delete (names; what was painted with them goes back to default). create_material creates or ' \
            'overwrites colour, alpha and texture.',
            kind: :write, preview: true,
            props: { 'action' => R.str('What to do', enum: %w[rename replace delete]), 'name' => R.str('Material'),
                     'new_name' => R.str('rename: new name'), 'with' => R.str('replace: the material to use instead'),
                     'names' => { 'type' => 'array', 'items' => { 'type' => 'string' }, 'description' => 'delete: materials' } },
            required: ['action']) do |args, ctx|
        m = model!
        find = ->(n) { m.materials[n.to_s] || raise(ToolError, "No material '#{n}'. list_materials shows them.") }
        case args['action']
        when 'rename'
          mt = find.call(args['name'])
          old = mt.display_name
          mt.name = args['new_name'].to_s
          { 'renamed' => old, 'name' => mt.display_name }
        when 'replace'
          from = find.call(args['name'])
          to = find.call(args['with'])
          all = m.entities.to_a + m.definitions.reject(&:image?).flat_map { |d| d.entities.to_a }
          hit = all.select { |e| e.respond_to?(:material) && e.material == from }
          hit.each { |e| e.material = to }
          back = all.select { |e| e.respond_to?(:back_material) && e.back_material == from }
          back.each { |e| e.back_material = to }
          ctx.modified(hit.reject { |e| e.is_a?(Sketchup::Face) })
          { 'replaced' => from.display_name, 'with' => to.display_name, 'entities' => hit.length + back.length }
        when 'delete'
          names = Array(args['names'])
          raise ToolError, 'names is empty.' if names.empty?

          mats = names.map { |n| find.call(n) }
          mats.each { |mt| m.materials.remove(mt) }
          ctx.deleted(mats.length)
          { 'deleted' => names }
        else raise ToolError, "Unknown action #{args['action']}"
        end
      end

      R.add('manage_scenes', 'Activate, update, rename or delete scenes',
            'Scenes (pages). action=activate (name: shows it), update (name: overwrite it with the current view), rename ' \
            '(name, new_name), delete (names). create_scene adds one.',
            kind: :write, action: 'view',
            props: { 'action' => R.str('What to do', enum: %w[activate update rename delete]), 'name' => R.str('Scene'),
                     'new_name' => R.str('rename: new name'),
                     'names' => { 'type' => 'array', 'items' => { 'type' => 'string' }, 'description' => 'delete: scenes' } },
            required: ['action']) do |args, ctx|
        pages = model!.pages
        find = ->(n) { pages[n.to_s] || raise(ToolError, "No scene '#{n}'. list_scenes shows them.") }
        case args['action']
        when 'activate'
          pages.selected_page = find.call(args['name'])
          { 'active' => pages.selected_page.name }
        when 'update'
          pg = find.call(args['name'])
          pg.update
          { 'updated' => pg.name }
        when 'rename'
          pg = find.call(args['name'])
          old = pg.name
          pg.name = args['new_name'].to_s
          { 'renamed' => old, 'name' => pg.name }
        when 'delete'
          names = Array(args['names'])
          raise ToolError, 'names is empty.' if names.empty?

          names.map { |n| find.call(n) }.each { |pg| pages.erase(pg) }
          ctx.deleted(names.length)
          { 'deleted' => names, 'scenes' => pages.length }
        else raise ToolError, "Unknown action #{args['action']}"
        end
      end

      R.add('manage_components', 'Rename, swap, reload, save or delete components',
            'Component definitions. action=rename (definition, new_name), replace (ids of instances -> definition: swap them, ' \
            'like change type), make_unique (ids: each instance gets its own definition), reload (definition, path: overwrite ' \
            'its geometry from a .skp), save_as (definition, path, overwrite: write it to a .skp), delete (definition: the ' \
            'definition and every instance of it).',
            kind: :write,
            props: { 'action' => R.str('What to do', enum: %w[rename replace make_unique reload save_as delete]),
                     'definition' => R.str('Definition name'), 'new_name' => R.str('rename: new name'), 'ids' => R.ids,
                     'path' => R.str('reload / save_as: .skp file'), 'overwrite' => R.bool('save_as: replace an existing file') },
            required: ['action']) do |args, ctx|
        m = model!
        defn = lambda do
          d = m.definitions[args['definition'].to_s]
          raise ToolError, "No component '#{args['definition']}'. list_components shows them." unless d && !d.group? && !d.image?

          d
        end
        case args['action']
        when 'rename'
          d = defn.call
          old = d.name
          d.name = args['new_name'].to_s
          { 'renamed' => old, 'name' => d.name }
        when 'replace'
          d = defn.call
          inst = find_all!(m, args['ids'])
          bad = inst.reject { |e| e.is_a?(Sketchup::ComponentInstance) }
          raise ToolError, "Only component instances can swap (#{bad.map(&:persistent_id).join(', ')} are not)." unless bad.empty?

          inst.each { |e| e.definition = d }
          ctx.modified(inst)
          { 'replaced' => inst.length, 'definition' => d.name }
        when 'make_unique'
          inst = find_all!(m, args['ids']).grep(Sketchup::ComponentInstance)
          inst.each(&:make_unique)
          ctx.modified(inst)
          { 'made_unique' => inst.length, 'definitions' => inst.map { |e| e.definition.name } }
        when 'reload'
          d = defn.call
          path = file_arg!(args)
          raise ToolError, "No file #{path}." unless File.file?(path)

          ok = d.respond_to?(:reload) ? d.reload(path) : nil
          raise ToolError, 'This SketchUp cannot reload a definition from a file (2016+ needed).' if ok.nil?

          ctx.file(path)
          ctx.modified(d.instances)
          { 'reloaded' => d.name, 'from' => path, 'instances' => d.instances.length }
        when 'save_as'
          d = defn.call
          path = file_arg!(args)
          no_clobber!(path, args)
          raise ToolError, "SketchUp did not write #{path}." unless d.save_as(path)

          ctx.file(path)
          { 'saved' => path, 'definition' => d.name }
        when 'delete'
          d = defn.call
          n = d.instances.length
          if m.definitions.respond_to?(:remove)
            m.definitions.remove(d)
          else
            d.instances.each(&:erase!)
            m.definitions.purge_unused
          end
          ctx.deleted(n + 1)
          { 'deleted' => args['definition'], 'instances_erased' => n }
        else raise ToolError, "Unknown action #{args['action']}"
        end
      end

      R.add('edit_entities', 'Reverse faces, soften edges, set text',
            'In-place edits. action=reverse_faces (ids of faces, or groups / components: every face inside), soften / ' \
            'unsoften (ids of edges, or groups / components: every edge inside), set_text (items [{id, text}]: overwrite a ' \
            'text label or dimension text).',
            kind: :write, preview: true,
            props: { 'action' => R.str('What to do', enum: %w[reverse_faces soften unsoften set_text]), 'ids' => R.ids,
                     'items' => { 'type' => 'array', 'items' => { 'type' => 'object' }, 'description' => 'set_text: [{id, text}]' } },
            required: ['action']) do |args, ctx|
        m = model!
        inside = lambda do |list, klass|
          list.flat_map do |e|
            if e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
              e.definition.entities.grep(klass)
            else
              e.is_a?(klass) ? [e] : []
            end
          end
        end
        case args['action']
        when 'reverse_faces'
          ents = find_all!(m, args['ids'])
          faces = inside.call(ents, Sketchup::Face)
          faces.each(&:reverse!)
          ctx.modified(ents)
          { 'reversed' => faces.length }
        when 'soften', 'unsoften'
          ents = find_all!(m, args['ids'])
          edges = inside.call(ents, Sketchup::Edge)
          on = args['action'] == 'soften'
          edges.each { |e| e.soft = on; e.smooth = on }
          ctx.modified(ents)
          { args['action'] => edges.length }
        when 'set_text'
          items = Array(args['items'])
          raise ToolError, 'items is empty: [{id, text}].' if items.empty?

          done = items.map do |it|
            e = find_all!(m, [it['id']]).first
            raise ToolError, "#{it['id']} is a #{type_of(e)}, not a text or dimension." unless e.respond_to?(:text=)

            old = e.text
            e.text = it['text'].to_s
            ctx.modified([e])
            { 'id' => it['id'], 'old' => old, 'new' => e.text }
          end
          { 'changed' => done.length, 'rows' => done }
        else raise ToolError, "Unknown action #{args['action']}"
        end
      end
    end
  end
end
