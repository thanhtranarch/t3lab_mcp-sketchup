require 'json'
require 'stringio'
require 'tmpdir'
require 'base64'

# The tools. Entities are addressed by persistent id (stable across saves). Lengths mm, areas m², volumes m³, angles
# degrees, points [x, y, z] in model axes. Each change is one undo step (Server#run). Names, tags, attribute values come
# from models written by people: tools return them as data.
module T3Lab
  module SketchUpMCP
    module Tools
      R = Registry
      IN_PER_MM = 1.0 / 25.4
      SQIN_PER_M2 = 1550.0031000062
      CUIN_PER_M3 = 61_023.744094732

      module_function

      # ---------------------------------------------------------------- helpers

      def text_result(text, is_error = false)
        r = { 'content' => [{ 'type' => 'text', 'text' => text }] }
        r['isError'] = true if is_error
        r
      end

      def json_result(obj, is_error = false)
        text_result(JSON.generate(obj), is_error)
      end

      def model_name(model)
        path = model.path.to_s
        path.empty? ? (model.title.to_s.empty? ? 'Untitled' : "#{model.title}.skp") : File.basename(path)
      end

      def model!
        m = Sketchup.active_model
        raise ToolError, 'No model is open in SketchUp.' unless m

        m
      end

      def find(model, id)
        return nil unless model && id

        e = model.find_entity_by_persistent_id(id.to_i)
        e && e.valid? ? e : nil
      end

      def find_all!(model, ids)
        raise ToolError, 'ids is required (persistent ids from query_entities / get_selection).' unless ids.is_a?(Array) && !ids.empty?

        found = ids.map { |id| [id, find(model, id)] }
        missing = found.select { |_, e| e.nil? }.map(&:first)
        raise ToolError, "No entity with persistent id #{missing.join(', ')} (deleted, or in another model)." unless missing.empty?

        found.map(&:last)
      end

      def to_mm(len)
        (len.to_f * 25.4).round(3)
      end

      def from_mm(v)
        v.to_f * IN_PER_MM
      end

      def pt(a, what = 'point')
        raise ToolError, "#{what} must be [x, y] or [x, y, z] in mm." unless a.is_a?(Array) && a.length >= 2

        Geom::Point3d.new(from_mm(a[0]), from_mm(a[1]), from_mm(a[2] || 0))
      end

      def vec(a, what = 'vector')
        raise ToolError, "#{what} must be [dx, dy, dz] in mm." unless a.is_a?(Array) && a.length >= 2

        Geom::Vector3d.new(from_mm(a[0]), from_mm(a[1]), from_mm(a[2] || 0))
      end

      def out_pt(p)
        [to_mm(p.x), to_mm(p.y), to_mm(p.z)]
      end

      def bounds(e)
        bb = e.bounds
        { 'min' => out_pt(bb.min), 'max' => out_pt(bb.max) }
      end

      def type_of(e)
        case e
        when Sketchup::Face then 'face'
        when Sketchup::Edge then 'edge'
        when Sketchup::Group then 'group'
        when Sketchup::ComponentInstance then 'component'
        when Sketchup::Text then 'text'
        when Sketchup::Dimension then 'dimension'
        when Sketchup::ConstructionLine, Sketchup::ConstructionPoint then 'guide'
        else e.typename.downcase
        end
      end

      def summary(e, detail = 'summary')
        h = { 'id' => e.persistent_id, 'type' => type_of(e) }
        h['name'] = e.name if e.respond_to?(:name) && !e.name.to_s.empty?
        h['definition'] = e.definition.name if e.is_a?(Sketchup::ComponentInstance)
        h['tag'] = e.layer.name if e.respond_to?(:layer) && e.layer
        h['material'] = e.material.display_name if e.respond_to?(:material) && e.material
        h['hidden'] = true if e.respond_to?(:hidden?) && e.hidden?
        h['area_m2'] = (e.area / SQIN_PER_M2).round(4) if e.is_a?(Sketchup::Face)
        h['length_mm'] = to_mm(e.length) if e.is_a?(Sketchup::Edge)
        if detail == 'full'
          h['bounds'] = bounds(e) if e.respond_to?(:bounds)
          if (e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)) && e.manifold?
            h['volume_m3'] = (e.volume / CUIN_PER_M3).round(6)
          end
          dicts = e.attribute_dictionaries
          if dicts
            h['attributes'] = dicts.each_with_object({}) do |d, acc|
              acc[d.name] = d.each_pair.each_with_object({}) { |(k, v), m| m[k] = v.is_a?(Numeric) || v.is_a?(String) || v == true || v == false || v.nil? ? v : v.to_s }
            end
          end
        end
        h
      end

      def tag!(model, name)
        return nil if name.nil? || name.to_s.empty?

        model.layers[name] || model.layers.add(name)
      end

      def material!(model, name)
        return nil if name.nil? || name.to_s.empty?

        model.materials[name] || raise(ToolError, "No material '#{name}'. list_materials shows them; create_material adds one.")
      end

      def wrap_group(model, ents, args)
        g = ents.add_group
        g.name = args['name'].to_s if args['name']
        g.layer = tag!(model, args['tag']) if args['tag']
        g.material = material!(model, args['material']) if args['material']
        g
      end

      def no_clobber!(path, args)
        return unless File.exist?(path) && !args['overwrite']

        raise ToolError, "#{path} exists. Give overwrite=true to replace it, or another path."
      end

      def file_arg!(args, key = 'path')
        path = args[key].to_s.strip
        raise ToolError, "#{key} is required (a full file path)." if path.empty?

        File.expand_path(path)
      end

      # ---------------------------------------------------------------- status

      R.add('get_status', 'Get status',
            'SketchUp version, the open model (name, path, units, modified), counts of entities, components, tags, ' \
            'materials and scenes, and the selection. Start here.') do |_args, _ctx|
        m = model!
        opts = m.options['UnitsOptions']
        {
          'sketchup' => Sketchup.version, 'model' => model_name(m), 'path' => m.path.to_s, 'modified' => m.modified?,
          'units_length_format' => opts ? opts['LengthUnit'] : nil, 'tool_units' => 'mm, m², m³, degrees',
          'entities' => m.active_entities.length, 'components' => m.definitions.count { |d| !d.group? && !d.image? },
          'tags' => m.layers.length, 'materials' => m.materials.length, 'scenes' => m.pages.length,
          'selection' => m.selection.length, 'in_group' => !m.active_path.nil?,
          'agent_cursors' => AgentCursors.enabled
        }
      end

      # ---------------------------------------------------------------- read

      R.add('query_entities', 'Query entities',
            'Entities of the open context (or the whole model with deep=true): type, name, tag, material, area / length; ' \
            'detail=count first on big models, full adds bounds, volume and attributes.',
            props: {
              'type' => R.str('Only this type', enum: %w[all face edge group component text dimension guide]),
              'tag' => R.str('Only entities on this tag'), 'material' => R.str('Only this material'),
              'name' => R.str('Only names / definition names containing this text'),
              'selection' => R.bool('Only the selection'), 'deep' => R.bool('Also inside groups and components'),
              'detail' => R.str('count, summary (default) or full', enum: %w[count summary full]),
              'limit' => R.int('Max rows (default 200)'), 'offset' => R.int('Skip this many rows')
            }) do |args, _ctx|
        m = model!
        list = args['selection'] ? m.selection.to_a : m.active_entities.to_a
        if args['deep']
          stack = list.dup
          list = []
          until stack.empty?
            e = stack.shift
            list << e
            stack.concat(e.definition.entities.to_a) if e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)
          end
        end
        t = args['type'].to_s
        list = list.select { |e| type_of(e) == t } unless t.empty? || t == 'all'
        list = list.select { |e| e.respond_to?(:layer) && e.layer && e.layer.name == args['tag'] } if args['tag']
        list = list.select { |e| e.respond_to?(:material) && e.material && e.material.display_name == args['material'] } if args['material']
        if args['name']
          w = args['name'].to_s.downcase
          list = list.select do |e|
            n = (e.respond_to?(:name) ? e.name.to_s : '') + ' ' + (e.is_a?(Sketchup::ComponentInstance) ? e.definition.name : '')
            n.downcase.include?(w)
          end
        end
        counts = list.group_by { |e| type_of(e) }.transform_values(&:length)
        next({ 'count' => list.length, 'by_type' => counts }) if args['detail'] == 'count'

        offset = args['offset'].to_i
        limit = (args['limit'] || 200).to_i
        rows = list[offset, limit] || []
        { 'count' => list.length, 'by_type' => counts, 'offset' => offset, 'rows' => rows.map { |e| summary(e, args['detail'] || 'summary') } }
      end

      R.add('get_selection', 'Get selection', 'What the user has selected, with ids for the other tools.',
            props: { 'detail' => R.str('summary (default) or full', enum: %w[summary full]) }) do |args, _ctx|
        m = model!
        { 'count' => m.selection.length, 'rows' => m.selection.to_a.first(500).map { |e| summary(e, args['detail'] || 'summary') } }
      end

      R.add('get_entity_info', 'Get entity info', 'Full detail of entities by id: bounds, volume (solids), attributes, transformation.',
            props: { 'ids' => R.ids }, required: ['ids']) do |args, _ctx|
        m = model!
        rows = find_all!(m, args['ids']).map do |e|
          h = summary(e, 'full')
          if e.respond_to?(:transformation)
            t = e.transformation
            h['origin'] = out_pt(t.origin)
            h['scale'] = [t.xscale, t.yscale, t.zscale].map { |v| v.round(6) }
          end
          h
        end
        { 'rows' => rows }
      end

      R.add('list_components', 'List components', 'Component definitions in the model: name, instances, file it came from.',
            props: { 'used_only' => R.bool('Only definitions with instances') }) do |args, _ctx|
        defs = model!.definitions.reject { |d| d.group? || d.image? }
        defs = defs.reject { |d| d.instances.empty? } if args['used_only']
        { 'count' => defs.length, 'rows' => defs.map { |d| { 'name' => d.name, 'instances' => d.instances.length, 'description' => d.description, 'path' => d.path.to_s } } }
      end

      R.add('list_tags', 'List tags', 'Tags (layers): name, visible, colour, how many entities use them.') do |_args, _ctx|
        m = model!
        used = Hash.new(0)
        m.entities.each { |e| used[e.layer.name] += 1 if e.respond_to?(:layer) && e.layer }
        { 'rows' => m.layers.map { |l| { 'name' => l.name, 'visible' => l.visible?, 'color' => l.color.to_a.first(3), 'top_level_entities' => used[l.name] } } }
      end

      R.add('list_materials', 'List materials', 'Materials: name, colour, alpha, texture file.') do |_args, _ctx|
        { 'rows' => model!.materials.map { |mt| { 'name' => mt.display_name, 'color' => mt.color.to_a.first(3), 'alpha' => mt.alpha.round(3), 'texture' => mt.texture ? mt.texture.filename : nil } } }
      end

      R.add('list_scenes', 'List scenes', 'Scenes (pages): name, description, which one is selected.') do |_args, _ctx|
        pages = model!.pages
        { 'selected' => pages.selected_page ? pages.selected_page.name : nil, 'rows' => pages.map { |p| { 'name' => p.name, 'description' => p.description } } }
      end

      R.add('measure', 'Measure', 'Distance between two points, total area of faces, length of edges, volume of solid groups / components (by ids).',
            props: { 'from' => R.point('Start point'), 'to' => R.point('End point'), 'ids' => R.ids }) do |args, _ctx|
        out = {}
        out['distance_mm'] = to_mm(pt(args['from'], 'from').distance(pt(args['to'], 'to'))) if args['from'] && args['to']
        if args['ids']
          ents = find_all!(model!, args['ids'])
          faces = ents.grep(Sketchup::Face)
          edges = ents.grep(Sketchup::Edge)
          solids = ents.select { |e| (e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)) && e.manifold? }
          out['area_m2'] = (faces.sum(&:area) / SQIN_PER_M2).round(4) unless faces.empty?
          out['length_mm'] = to_mm(edges.sum(&:length)) unless edges.empty?
          out['volume_m3'] = (solids.sum(&:volume) / CUIN_PER_M3).round(6) unless solids.empty?
          out['not_solid'] = ents.select { |e| (e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance)) && !e.manifold? }.map(&:persistent_id)
        end
        raise ToolError, 'Give from + to, or ids.' if out.empty?

        out
      end

      R.add('screenshot', 'Screenshot', 'An image of the current SketchUp view (what the user sees), for you to look at.',
            action: 'view', props: { 'width' => R.int('Pixels (default 1280)'), 'transparent' => R.bool('Transparent background') }) do |args, ctx|
        path = File.join(Dir.tmpdir, "t3lab_sketchup_#{Process.pid}.png")
        model!.active_view.write_image(filename: path, width: (args['width'] || 1280).to_i, antialias: true, transparent: args['transparent'] ? true : false)
        data = Base64.strict_encode64(File.binread(path))
        [{ 'type' => 'image', 'data' => data, 'mimeType' => 'image/png' }, { 'type' => 'text', 'text' => JSON.generate('path' => path) }]
      end

      R.add('zoom', 'Zoom', 'Zoom the view to entities (ids), or to the whole model.', action: 'view',
            props: { 'ids' => R.ids }) do |args, _ctx|
        m = model!
        if args['ids'] && !args['ids'].empty?
          m.active_view.zoom(find_all!(m, args['ids']))
        else
          m.active_view.zoom_extents
        end
        { 'zoomed' => true }
      end

      R.add('select_entities', 'Select entities', 'Replace the user\'s selection with these entities (ids); empty list clears it.',
            action: 'view', props: { 'ids' => R.ids, 'zoom' => R.bool('Also zoom to them') }) do |args, _ctx|
        m = model!
        ents = args['ids'] && !args['ids'].empty? ? find_all!(m, args['ids']) : []
        m.selection.clear
        m.selection.add(ents) unless ents.empty?
        m.active_view.zoom(ents) if args['zoom'] && !ents.empty?
        { 'selected' => ents.length }
      end

      # ---------------------------------------------------------------- create

      R.add('create_box', 'Create box', 'A box as a group: origin corner, width (x), depth (y), height (z) in mm.',
            kind: :write, preview: true, action: 'create',
            props: { 'origin' => R.point('Corner'), 'width' => R.num('mm along x'), 'depth' => R.num('mm along y'),
                     'height' => R.num('mm along z'), 'name' => R.str('Group name'), 'tag' => R.str('Tag (created if missing)'),
                     'material' => R.str('Material name') },
            required: %w[width depth height]) do |args, ctx|
        m = model!
        g = wrap_group(m, m.active_entities, args)
        o = pt(args['origin'] || [0, 0, 0], 'origin')
        w = from_mm(args['width'])
        d = from_mm(args['depth'])
        h = from_mm(args['height'])
        raise ToolError, 'width, depth and height must be > 0.' unless w > 0 && d > 0 && h > 0

        face = g.entities.add_face(o, o + [w, 0, 0], o + [w, d, 0], o + [0, d, 0])
        face.reverse! if face.normal.z < 0
        face.pushpull(h)
        ctx.created(g)
        summary(g, 'full')
      end

      R.add('create_face', 'Create face',
            'A face from 3+ points (mm), optionally pushed / pulled to a solid; group=true (default) keeps it in its own group.',
            kind: :write, preview: true, action: 'create',
            props: { 'points' => R.points('Outline'), 'pushpull' => R.num('Extrude by this many mm (+ along the normal)'),
                     'group' => R.bool('Wrap in a group (default true)'), 'name' => R.str('Group name'),
                     'tag' => R.str('Tag'), 'material' => R.str('Material') },
            required: ['points']) do |args, ctx|
        m = model!
        pts = Array(args['points']).map { |p| pt(p) }
        raise ToolError, 'A face needs at least 3 points.' if pts.length < 3

        grouped = args['group'] != false
        target = grouped ? wrap_group(m, m.active_entities, args) : nil
        ents = grouped ? target.entities : m.active_entities
        face = ents.add_face(pts)
        raise ToolError, 'SketchUp could not make a face (points not planar, or collinear).' unless face

        face.material = material!(m, args['material']) if args['material'] && !grouped
        face.pushpull(from_mm(args['pushpull'])) if args['pushpull'].to_f != 0
        ctx.created(grouped ? target : face)
        summary(grouped ? target : face, 'full')
      end

      R.add('draw_edges', 'Draw edges', 'Edges through the points (a polyline; closed=true joins the last to the first).',
            kind: :write, preview: true, action: 'create',
            props: { 'points' => R.points('Vertices'), 'closed' => R.bool('Close the loop') }, required: ['points']) do |args, ctx|
        m = model!
        pts = Array(args['points']).map { |p| pt(p) }
        raise ToolError, 'At least 2 points.' if pts.length < 2

        pts << pts.first if args['closed']
        edges = m.active_entities.add_edges(pts)
        ctx.created(edges)
        { 'edges' => edges.map(&:persistent_id), 'faces_made' => edges.flat_map(&:faces).uniq.length }
      end

      R.add('push_pull', 'Push / pull', 'Push or pull a face by a distance in mm (+ along its normal).',
            kind: :write, preview: true, props: { 'id' => R.int('Face id'), 'distance' => R.num('mm') }, required: %w[id distance]) do |args, ctx|
        m = model!
        face = find_all!(m, [args['id']]).first
        raise ToolError, "#{args['id']} is a #{type_of(face)}, not a face." unless face.is_a?(Sketchup::Face)

        parent = face.parent
        face.pushpull(from_mm(args['distance']))
        ctx.modified(parent.is_a?(Sketchup::ComponentDefinition) ? parent.instances : [])
        { 'pushed' => true }
      end

      R.add('create_group', 'Create group', 'Group entities (ids) that share one context; or explode=true to explode groups / components.',
            kind: :write, preview: true, props: { 'ids' => R.ids, 'name' => R.str('Group name'), 'explode' => R.bool('Explode instead'),
                                   'component' => R.str('Make a component with this definition name instead of a group') },
            required: ['ids']) do |args, ctx|
        m = model!
        ents = find_all!(m, args['ids'])
        if args['explode']
          made = ents.select { |e| e.respond_to?(:explode) }.flat_map(&:explode)
          ctx.deleted(ents.length)
          next({ 'exploded' => ents.length, 'entities' => made.select { |e| e.respond_to?(:persistent_id) }.length })
        end
        parents = ents.map(&:parent).uniq
        raise ToolError, 'All entities must be in the same context (same group or the model).' if parents.length > 1

        container = parents.first.entities
        g = container.add_group(ents)
        g.name = args['name'].to_s if args['name']
        g = g.to_component.tap { |c| c.definition.name = args['component'] } if args['component']
        ctx.created(g)
        summary(g, 'full')
      end

      R.add('place_component', 'Place component',
            'Place a component: a definition in the model (definition) or a .skp file (path, loaded first). ' \
            'Position mm, rotation degrees about z, uniform scale.',
            kind: :write, preview: true, action: 'create',
            props: { 'definition' => R.str('Definition name in the model'), 'path' => R.str('A .skp file to load'),
                     'position' => R.point('Insertion point'), 'rotation' => R.num('Degrees about z'),
                     'scale' => R.num('Uniform scale (default 1)'), 'tag' => R.str('Tag'), 'name' => R.str('Instance name') }) do |args, ctx|
        m = model!
        if args['path']
          path = file_arg!(args)
          raise ToolError, "No file #{path}." unless File.file?(path)

          defn = m.definitions.load(path)
          ctx.file(path)
        else
          defn = m.definitions[args['definition'].to_s]
          raise ToolError, "No component '#{args['definition']}'. list_components shows them, or give path to a .skp." unless defn
        end
        t = Geom::Transformation.new(pt(args['position'] || [0, 0, 0], 'position'))
        t *= Geom::Transformation.rotation(ORIGIN, Z_AXIS, args['rotation'].to_f.degrees) if args['rotation']
        t *= Geom::Transformation.scaling(args['scale'].to_f) if args['scale']
        inst = m.active_entities.add_instance(defn, t)
        inst.layer = tag!(m, args['tag']) if args['tag']
        inst.name = args['name'].to_s if args['name']
        ctx.created(inst)
        summary(inst, 'full')
      end

      R.add('create_text', 'Create text', 'A text label at a point (leader to the point, offset in mm).', kind: :write, preview: true, action: 'create',
            props: { 'text' => R.str('Text'), 'point' => R.point('Where it points'), 'offset' => R.point('Leader vector') },
            required: %w[text point]) do |args, ctx|
        m = model!
        t = m.active_entities.add_text(args['text'].to_s, pt(args['point']), vec(args['offset'] || [500, 500, 500], 'offset'))
        ctx.created(t)
        { 'id' => t.persistent_id }
      end

      # ---------------------------------------------------------------- modify

      R.add('transform_entities', 'Transform entities',
            'Move (mm), rotate (degrees about z through center, default the entities\' center) and / or scale entities (ids).',
            kind: :write, preview: true,
            props: { 'ids' => R.ids, 'move' => R.point('Move by'), 'rotate' => R.num('Degrees about z'),
                     'center' => R.point('Rotation / scale center'), 'scale' => R.num('Uniform scale') },
            required: ['ids']) do |args, ctx|
        m = model!
        ents = find_all!(m, args['ids'])
        bb = Geom::BoundingBox.new
        ents.each { |e| bb.add(e.bounds) if e.respond_to?(:bounds) }
        c = args['center'] ? pt(args['center'], 'center') : bb.center
        t = Geom::Transformation.new
        t = Geom::Transformation.scaling(c, args['scale'].to_f) * t if args['scale']
        t = Geom::Transformation.rotation(c, Z_AXIS, args['rotate'].to_f.degrees) * t if args['rotate']
        t = Geom::Transformation.translation(vec(args['move'], 'move')) * t if args['move']
        ents.first.parent.entities.transform_entities(t, ents)
        ctx.modified(ents)
        { 'transformed' => ents.length }
      end

      R.add('copy_entities', 'Copy entities', 'Copy groups / components (ids) count times, each offset by offset mm from the last.',
            kind: :write, preview: true, action: 'create',
            props: { 'ids' => R.ids, 'offset' => R.point('Offset per copy'), 'count' => R.int('Copies (default 1)') },
            required: %w[ids offset]) do |args, ctx|
        m = model!
        ents = find_all!(m, args['ids'])
        bad = ents.reject { |e| e.is_a?(Sketchup::Group) || e.is_a?(Sketchup::ComponentInstance) }
        raise ToolError, "Only groups and components copy (#{bad.map(&:persistent_id).join(', ')} are not)." unless bad.empty?

        made = []
        (1..[(args['count'] || 1).to_i, 1].max).each do |i|
          step = vec(args['offset'], 'offset')
          step.length = step.length * i if step.length > 0
          ents.each do |e|
            copy = e.parent.entities.add_instance(e.definition, Geom::Transformation.translation(step) * e.transformation)
            copy.layer = e.layer
            copy.material = e.material
            copy.name = e.name if e.is_a?(Sketchup::Group)
            made << copy
          end
        end
        ctx.created(made)
        { 'created' => made.map(&:persistent_id) }
      end

      R.add('delete_entities', 'Delete entities', 'Erase entities (ids). One undo step.', kind: :write, preview: true, action: 'delete', destructive: true,
            props: { 'ids' => R.ids }, required: ['ids']) do |args, ctx|
        m = model!
        ents = find_all!(m, args['ids'])
        n = ents.length
        ents.group_by(&:parent).each { |parent, list| parent.entities.erase_entities(list) }
        ctx.deleted(n)
        { 'deleted' => n }
      end

      R.add('set_properties', 'Set properties', 'Set name, tag, material, hidden or locked on entities (ids).', kind: :write, preview: true,
            props: { 'ids' => R.ids, 'name' => R.str('Name (groups / components)'), 'tag' => R.str('Tag (created if missing)'),
                     'material' => R.str('Material ("" removes it)'), 'hidden' => R.bool('Hidden'), 'locked' => R.bool('Locked') },
            required: ['ids']) do |args, ctx|
        m = model!
        ents = find_all!(m, args['ids'])
        tag = args.key?('tag') ? tag!(m, args['tag']) : nil
        mat = args.key?('material') && !args['material'].to_s.empty? ? material!(m, args['material']) : nil
        ents.each do |e|
          e.name = args['name'].to_s if args.key?('name') && e.respond_to?(:name=)
          e.layer = tag if tag && e.respond_to?(:layer=)
          e.material = mat if args.key?('material') && e.respond_to?(:material=)
          e.hidden = args['hidden'] if args.key?('hidden') && e.respond_to?(:hidden=)
          e.locked = args['locked'] if args.key?('locked') && e.respond_to?(:locked=)
        end
        ctx.modified(ents)
        { 'changed' => ents.length }
      end

      R.add('create_tag', 'Create tag', 'Add a tag (layer) or change its colour / visibility.', kind: :write, preview: true, action: 'create',
            props: { 'name' => R.str('Tag name'), 'color' => R.str('#RRGGBB'), 'visible' => R.bool('Visible') }, required: ['name']) do |args, _ctx|
        m = model!
        l = tag!(m, args['name'])
        l.color = Sketchup::Color.new(args['color']) if args['color']
        l.visible = args['visible'] if args.key?('visible')
        { 'name' => l.name, 'visible' => l.visible? }
      end

      R.add('create_material', 'Create material', 'Add a material (or change one): colour #RRGGBB, alpha 0-1, texture image path.',
            kind: :write, preview: true, action: 'create',
            props: { 'name' => R.str('Name'), 'color' => R.str('#RRGGBB'), 'alpha' => R.num('0 to 1'),
                     'texture' => R.str('Image file'), 'texture_size' => R.num('Texture width in mm') },
            required: ['name']) do |args, ctx|
        m = model!
        mt = m.materials[args['name']] || m.materials.add(args['name'])
        mt.color = Sketchup::Color.new(args['color']) if args['color']
        mt.alpha = args['alpha'].to_f if args['alpha']
        if args['texture']
          path = file_arg!(args, 'texture')
          mt.texture = path
          mt.texture.size = from_mm(args['texture_size']) if args['texture_size']
          ctx.file(path)
        end
        { 'name' => mt.display_name }
      end

      R.add('set_attribute', 'Set attribute', 'Write an attribute (dictionary / key / value) on entities (ids); value null deletes the key.',
            kind: :write, preview: true,
            props: { 'ids' => R.ids, 'dictionary' => R.str('Dictionary'), 'key' => R.str('Key'),
                     'value' => { 'description' => 'Text, number, true/false or null' } },
            required: %w[ids dictionary key]) do |args, ctx|
        m = model!
        ents = find_all!(m, args['ids'])
        ents.each do |e|
          if args['value'].nil?
            e.delete_attribute(args['dictionary'], args['key'])
          else
            e.set_attribute(args['dictionary'], args['key'], args['value'])
          end
        end
        ctx.modified(ents)
        { 'changed' => ents.length }
      end

      R.add('create_scene', 'Create scene', 'Save the current view as a scene (or update the scene with that name).', kind: :write, action: 'view',
            props: { 'name' => R.str('Scene name'), 'description' => R.str('Description') }, required: ['name']) do |args, _ctx|
        m = model!
        page = m.pages[args['name']]
        if page
          page.update
        else
          page = m.pages.add(args['name'])
        end
        page.description = args['description'].to_s if args['description']
        { 'scene' => page.name, 'scenes' => m.pages.length }
      end

      R.add('purge_unused', 'Purge unused', 'Remove unused components, materials, tags and styles. One undo step.', kind: :write, preview: true,
            action: 'delete', destructive: true,
            props: { 'what' => { 'type' => 'array', 'items' => { 'type' => 'string', 'enum' => %w[components materials tags styles] },
                                 'description' => 'Default: all four' } }) do |args, ctx|
        m = model!
        what = args['what'].is_a?(Array) && !args['what'].empty? ? args['what'] : %w[components materials tags styles]
        before = { 'components' => m.definitions.length, 'materials' => m.materials.length, 'tags' => m.layers.length, 'styles' => m.styles.size }
        m.definitions.purge_unused if what.include?('components')
        m.materials.purge_unused if what.include?('materials')
        m.layers.purge_unused if what.include?('tags')
        m.styles.purge_unused if what.include?('styles')
        after = { 'components' => m.definitions.length, 'materials' => m.materials.length, 'tags' => m.layers.length, 'styles' => m.styles.size }
        removed = what.each_with_object({}) { |k, h| h[k] = before[k] - after[k] }
        ctx.deleted(removed.values.sum)
        { 'removed' => removed }
      end

      # ---------------------------------------------------------------- files

      EXPORTS = %w[skp dae obj stl fbx 3ds dwg dxf ifc kmz png jpg pdf].freeze

      R.add('export_model', 'Export model',
            'Export the model (or a 2D image of the view) to a file; the format comes from the extension: ' + EXPORTS.join(', ') +
            '. skp saves a copy and the open model stays as it is.',
            kind: :write, action: 'file',
            props: { 'path' => R.str('Output file (full path)'), 'selection_only' => R.bool('Only the selection (3D formats that support it)'),
                     'width' => R.int('Image width in pixels (png / jpg)'), 'overwrite' => R.bool('Replace an existing file (default false)') },
            required: ['path']) do |args, ctx|
        m = model!
        path = file_arg!(args)
        no_clobber!(path, args)
        ext = File.extname(path).delete('.').downcase
        raise ToolError, "Unsupported format .#{ext}; use one of #{EXPORTS.join(', ')}." unless EXPORTS.include?(ext)

        ok = case ext
             when 'skp' then m.save_copy(path)
             when 'png', 'jpg' then m.active_view.write_image(filename: path, width: (args['width'] || 1920).to_i, antialias: true)
             else m.export(path, show_summary: false, selectionset_only: args['selection_only'] ? true : false)
             end
        raise ToolError, "SketchUp did not write #{path} (no exporter for .#{ext} in this SketchUp edition?)." unless ok && File.exist?(path)

        ctx.file(path)
        { 'path' => path, 'bytes' => File.size(path) }
      end

      R.add('import_file', 'Import file', 'Import a file into the model (3D: dae, obj, stl, 3ds, dwg, dxf, ifc, skp; images: png, jpg).',
            kind: :write, action: 'file', props: { 'path' => R.str('File to import') }, required: ['path']) do |args, ctx|
        m = model!
        path = file_arg!(args)
        raise ToolError, "No file #{path}." unless File.file?(path)

        before = m.active_entities.to_a
        ok = m.import(path, show_summary: false)
        raise ToolError, "SketchUp could not import #{path}." unless ok

        ctx.file(path)
        made = m.active_entities.to_a - before
        ctx.created(made)
        { 'imported' => path, 'entities' => made.map(&:persistent_id) }
      end

      R.add('save_model', 'Save model', 'Save the open model (to its file, or to path: Save As).', kind: :write, action: 'file',
            props: { 'path' => R.str('Save As this file (.skp)'), 'overwrite' => R.bool('Save As over an existing file (default false)') }) do |args, ctx|
        m = model!
        path = args['path'] ? file_arg!(args) : m.path.to_s
        no_clobber!(path, args) if args['path'] && File.expand_path(path) != File.expand_path(m.path.to_s)
        raise ToolError, 'The model has never been saved: give path.' if path.empty?

        ok = args['path'] ? m.save(path) : m.save
        raise ToolError, "SketchUp did not save #{path}." unless ok

        ctx.file(path, background: false)
        { 'saved' => path }
      end

      R.add('open_model', 'Open model',
            'Open a .skp in SketchUp (it becomes the open model; SketchUp asks the user to save unsaved changes first).',
            kind: :write, action: 'file', props: { 'path' => R.str('.skp file') }, required: ['path']) do |args, ctx|
        path = file_arg!(args)
        raise ToolError, "No file #{path}." unless File.file?(path)

        ok = Sketchup.open_file(path)
        raise ToolError, "SketchUp did not open #{path} (the user may have cancelled)." unless ok

        ctx.file(path, background: false)
        { 'opened' => path }
      end

      # ---------------------------------------------------------------- code

      R.add('eval_ruby', 'Run Ruby', 'Run Ruby in SketchUp (the full SketchUp API). Returns the value of the last line and what was printed. ' \
                                     'One undo step. Prefer the dedicated tools; only for a person-watched client (tier experimental).',
            kind: :write, action: 'code', props: { 'code' => R.str('Ruby code') }, required: ['code']) do |args, _ctx|
        out = StringIO.new
        old = $stdout
        $stdout = out
        begin
          value = TOPLEVEL_BINDING.eval(args['code'].to_s, 't3lab_eval_ruby')
        ensure
          $stdout = old
        end
        { 'result' => value.inspect[0, 20_000], 'output' => out.string[0, 20_000] }
      end

      # ---------------------------------------------------------------- Agent Cursors

      R.add(AgentCursors::NARRATE_TOOL, 'Narrate',
            'Tell the user what you are doing: goal + tasks first, then step=N as you go, done=true at the end. ' \
            'Shown on the T3Lab Agent Cursors bar; changes nothing in the model.',
            props: { 'goal' => R.str('One line'), 'tasks' => { 'type' => 'array', 'items' => { 'type' => 'string' }, 'description' => 'Up to 8 short tasks' },
                     'step' => R.int('Task now in progress (1-based)'), 'done' => R.bool('All done') }) do |args, ctx|
        AgentCursors.narrate(ctx.step.agent, args['goal'], args['tasks'], args['step'], args['done'])
        { 'ok' => true, 'bar' => AgentCursors.enabled }
      end

      R.add(AgentCursors::CONTROL_TOOL, 'Agent Cursors',
            'The T3Lab Agent Cursors bar: status, on (show it), pause (refuse AI changes). Only the user turns it off or resumes.',
            kind: :write, action: 'view', props: { 'action' => R.str('What to do', enum: %w[status on pause]) }) do |args, _ctx|
        case args['action']
        when 'on' then AgentCursors.set_enabled(true)
        when 'pause' then AgentCursors.set_paused(true)
        end
        v = AgentCursors.snapshot
        { 'enabled' => AgentCursors.enabled, 'paused' => AgentCursors.paused, 'agents' => v['agents'].length,
          'steps' => v['feed'].length, 'files' => v['files'] }
      end
    end
  end
end
