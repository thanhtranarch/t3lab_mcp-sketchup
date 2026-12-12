# How Agent Cursors looks and speaks: the same palettes, action / agent colours and words as T3Style.cs in
# T3Lab Revit MCP and T3Lab CAD MCP (and t3lab-revit-api core/agent_cursors.py). Change them together.
# Colours are T3 Lattice (T3Lab Harness design/design-system/tokens.css): LIGHT = Paper, DARK = Night; accent is the primary
# ink, not orange. Orange marks an external AI app's cursor; the brand orange is the logo's signal dot only.
module T3Lab
  module SketchUpMCP
    module T3Style
      LIGHT = {
        bg: '#FFFFFF', card: '#F5F5F5', line: '#EBEBEB', text: '#0A0A0A', text2: '#52525B', muted: '#5F5F69',
        faint: '#7A7A84', accent: '#0A0A0A', ok: '#2E9A41', bad: '#D93A2B', warn: '#B08F00', info: '#0B9DB8', track: '#E3E3E3'
      }.freeze
      DARK = {
        bg: '#141416', card: '#1B1B1E', line: '#222226', text: '#ECECEF', text2: '#A1A1AA', muted: '#8B8B95',
        faint: '#6E6E78', accent: '#F4F4F5', ok: '#5ACB6A', bad: '#F0503F', warn: '#EFD443', info: '#3FD0E8', track: '#2E2E33'
      }.freeze
      SIGNAL = '#EA680C'.freeze

      ACTIONS = {
        'create' => '#2E9A41', 'modify' => '#2563EB', 'delete' => '#D93A2B', 'view' => '#6E4FD6',
        'file' => '#0B9DB8', 'code' => '#B08F00', 'read' => '#7A7A84'
      }.freeze

      # External AI app (data-5), T3Lab Harness (coordinator cyan), no name; a second agent at the same time: a spare
      # (never orange, red or cyan).
      EXTERNAL = '#D2681A'.freeze
      HARNESS = '#0B9DB8'.freeze
      NEUTRAL = '#7A7A84'.freeze
      SPARE = %w[#2563EB #6E4FD6 #C42B7E #2E9A41 #B08F00].freeze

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

      # Display name and colour of an AI app from its MCP clientInfo.name (same rules as T3Style.Agent): orange for an
      # external app, cyan for T3Lab Harness, grey for no name.
      def self.agent(client_name)
        key = client_name.to_s.strip
        key = 'ai' if key.empty?
        lower = key.downcase
        return ['T3Lab Harness', HARNESS] if ['t3lab harness', 't3lab-harness', 't3lab_harness'].any? { |w| lower.include?(w) }
        return ['Claude Code', EXTERNAL] if lower.include?('claude-code') || lower == 'claude code'
        return ['Claude', EXTERNAL] if lower.include?('claude')
        return ['Cursor', EXTERNAL] if lower.include?('cursor')
        return ['ChatGPT', EXTERNAL] if %w[codex openai chatgpt].any? { |w| lower.include?(w) }
        return ['Gemini', EXTERNAL] if %w[gemini antigravity].any? { |w| lower.include?(w) }
        return ['Copilot', EXTERNAL] if ['copilot', 'vscode', 'visual studio'].any? { |w| lower.include?(w) }
        return ['Windsurf', EXTERNAL] if %w[windsurf cascade].any? { |w| lower.include?(w) }
        return ['AI', NEUTRAL] if key == 'ai'
        [key.length > 16 ? key[0, 16] : key, EXTERNAL]
      end

      def self.extra(name, n)
        SPARE[(stable_hash(name) + n) % SPARE.length]
      end

      # T3Style.Distinct: its own colour (n = 1) unless a live agent has it, else the first free spare, so two agents at
      # the same time never share a colour.
      def self.distinct(wanted, name, n, used)
        return wanted if n == 1 && !used.include?(wanted)

        start = (stable_hash(name) + n) % SPARE.length
        SPARE.length.times do |i|
          c = SPARE[(start + i) % SPARE.length]
          return c unless used.include?(c)
        end
        extra(name, n)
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
