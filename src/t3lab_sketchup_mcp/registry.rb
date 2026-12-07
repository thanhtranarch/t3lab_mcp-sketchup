require 'json'

# Tool registry: name, schema, kind (read / write), action (the Agent Cursors colour) and the handler.
# Handlers get (args, ctx) and return a Hash (sent as JSON text) or an Array of MCP content blocks.
# Lengths are millimetres, areas m², volumes m³, angles degrees (as in T3Lab Revit MCP).
module T3Lab
  module SketchUpMCP
    class ToolError < StandardError; end

    module Registry
      Tool = Struct.new(:name, :title, :description, :props, :required, :kind, :action, :handler, :destructive)
      TOOLS = {}

      # kind: :read or :write. action: read create modify delete file view code.
      def self.add(name, title, description, kind: :read, action: nil, props: {}, required: [], destructive: false, &handler)
        action ||= kind == :read ? 'read' : 'modify'
        TOOLS[name] = Tool.new(name, title, description, props, required, kind, action, handler, destructive)
      end

      def self.get(name)
        TOOLS[name]
      end

      def self.list
        TOOLS.values.map do |t|
          schema = { 'type' => 'object', 'properties' => t.props }
          schema['required'] = t.required unless t.required.empty?
          {
            'name' => t.name, 'title' => t.title, 'description' => t.description, 'inputSchema' => schema,
            'annotations' => { 'title' => t.title, 'readOnlyHint' => t.kind == :read,
                               'destructiveHint' => t.destructive, 'openWorldHint' => false }
          }
        end
      end

      # ---- schema helpers
      def self.str(desc, enum: nil)
        h = { 'type' => 'string', 'description' => desc }
        h['enum'] = enum if enum
        h
      end

      def self.num(desc)
        { 'type' => 'number', 'description' => desc }
      end

      def self.int(desc)
        { 'type' => 'integer', 'description' => desc }
      end

      def self.bool(desc)
        { 'type' => 'boolean', 'description' => desc }
      end

      def self.ids(desc = 'Entity persistent ids (from query_entities / get_selection)')
        { 'type' => 'array', 'items' => { 'type' => 'integer' }, 'description' => desc }
      end

      def self.point(desc)
        { 'type' => 'array', 'items' => { 'type' => 'number' }, 'description' => desc + ' [x, y, z] in mm' }
      end

      def self.points(desc)
        { 'type' => 'array', 'items' => { 'type' => 'array', 'items' => { 'type' => 'number' } }, 'description' => desc + ' [[x, y, z], ...] in mm' }
      end
    end
  end
end
