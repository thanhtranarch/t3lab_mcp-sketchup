# How Agent Cursors looks and speaks: the same palettes, action / agent colours and words as T3Style.cs in
# T3Lab Revit MCP and T3Lab CAD MCP (and t3lab-revit-api core/agent_cursors.py). Change them together.
module T3Lab
  module SketchUpMCP
    module T3Style
      LIGHT = {
        bg: '#FFFFFF', card: '#F3F4F6', line: '#E5E7EB', text: '#111827', text2: '#374151', muted: '#6B7280',
        faint: '#9CA3AF', accent: '#EA680C', ok: '#16A34A', bad: '#DC2626', warn: '#B45309', info: '#2563EB', track: '#D1D5DB'
      }.freeze
      DARK = {
        bg: '#1E2430', card: '#273042', line: '#334155', text: '#F8FAFC', text2: '#CBD5E1', muted: '#94A3B8',
        faint: '#64748B', accent: '#F27522', ok: '#4ADE80', bad: '#F87171', warn: '#FBBF24', info: '#93C5FD', track: '#475569'
      }.freeze

      ACTIONS = {
        'create' => '#16A34A', 'modify' => '#2563EB', 'delete' => '#DC2626', 'view' => '#7C3AED',
        'file' => '#0891B2', 'code' => '#D97706', 'read' => '#64748B'
      }.freeze

      SPARE = %w[#E11D48 #0EA5E9 #22C55E #F59E0B #8B5CF6 #14B8A6].freeze

      TITLE = 'T3Lab Agent Cursors'.freeze
      EMPTY = 'Waiting for an AI app'.freeze
      PAUSED_NOTE = 'Paused: AI changes are refused until you press Resume. Read-only tools still run.'.freeze
      # Rows: the bar keeps FEED_SIZE steps and FILES_MAX files; FEED_SHOWN / FILES_SHOWN rows show, the rest scroll
      # (t3lab-revit-api 2026-12-02: every file listed, earlier steps a scroll away).
      FEED_SIZE = 30
      FEED_SHOWN = 6
      FILES_MAX = 30
      FILES_SHOWN = 5
      AGENT_ROWS = 3

      def self.empty_hint(host)
        "When Claude, ChatGPT, Cursor or another AI app works in #{host} through T3Lab MCP, each step shows here."
      end

      # Display name and colour of an AI app from its MCP clientInfo.name (same rules as T3Style.Agent).
      def self.agent(client_name)
        key = client_name.to_s.strip
        key = 'ai' if key.empty?
        lower = key.downcase
        return ['Claude Code', '#B4532A'] if lower.include?('claude-code') || lower == 'claude code'
        return ['Claude', '#D97757'] if lower.include?('claude')
        return ['Cursor', '#7C3AED'] if lower.include?('cursor')
        return ['ChatGPT', '#10A37F'] if %w[codex openai chatgpt].any? { |w| lower.include?(w) }
        return ['Gemini', '#4285F4'] if %w[gemini antigravity].any? { |w| lower.include?(w) }
        return ['Copilot', '#0078D4'] if ['copilot', 'vscode', 'visual studio'].any? { |w| lower.include?(w) }
        return ['Windsurf', '#14B8A6'] if %w[windsurf cascade].any? { |w| lower.include?(w) }
        return ['AI', '#64748B'] if key == 'ai'
        [key.length > 16 ? key[0, 16] : key, SPARE[stable_hash(key) % SPARE.length]]
      end

      def self.extra(name, n)
        SPARE[(stable_hash(name) + n) % SPARE.length]
      end

      # Same number as T3Style.StableHash in C#.
      def self.stable_hash(s)
        h = 17
        s.each_char { |c| h = (h * 31 + c.ord) & 0xFFFFFFFF }
        h -= 0x100000000 if h >= 0x80000000
        h & 0x7FFFFFFF
      end

      def self.palette(dark)
        dark ? DARK : LIGHT
      end
    end
  end
end
