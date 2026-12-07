# The one SketchUp slot, shared fairly by every AI app (same order as Conductor.cs in T3Lab Revit / CAD MCP and
# t3lab-revit-api core/conductor.py): lane class (person / lead 1, task 2, auto 3; one class up per AGING_S waited),
# then the agent served longest ago (round robin), then arrival. A call that cannot start before its deadline is
# answered sketchup_busy and never runs later. SketchUp runs Ruby on one thread: the server pump asks for the next
# call between calls. Pure Ruby, no SketchUp API (tests/test_conductor.rb).
module T3Lab
  module SketchUpMCP
    class Conductor
      AGING_S = 15.0
      LANES = { 'person' => 1, 'lead' => 1, 'task' => 2, 'auto' => 3 }.freeze

      Waiter = Struct.new(:seq, :agent, :tool, :klass, :arrived, :deadline, :job)
      Slot = Struct.new(:agent, :tool, :since)

      attr_reader :holder, :last_holder

      def initialize(clock = nil)
        @clock = clock || -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
        @waiting = []
        @served = {}      # agent -> time it last got the slot
        @seq = 0
        @holder = nil
      end

      def waiting
        @waiting.length
      end

      def busy?
        !@holder.nil?
      end

      # Queue a call; job is what the caller runs when it gets the slot.
      def enqueue(agent, tool, lane, wait_s, job)
        now = @clock.call
        @seq += 1
        w = Waiter.new(@seq, agent.to_s, tool.to_s, LANES.fetch(lane.to_s, 1), now, now + [wait_s.to_f, 0.0].max, job)
        @waiting << w
        w
      end

      # Calls whose deadline passed: removed and returned (the caller answers them busy).
      def expired
        now = @clock.call
        gone, @waiting = @waiting.partition { |w| w.deadline <= now }
        gone
      end

      # How many are ahead of w in the current order.
      def ahead(w)
        order.index(w) || 0
      end

      def order
        now = @clock.call
        @waiting.sort_by do |w|
          aged = [w.klass - ((now - w.arrived) / AGING_S).floor, 1].max
          [aged, @served.fetch(w.agent, -Float::INFINITY), w.seq]
        end
      end

      # The next call to run (removed from the line and holding the slot), or nil.
      def take
        w = order.first
        return nil unless w

        @waiting.delete(w)
        @holder = Slot.new(w.agent, w.tool, @clock.call)
        @served[w.agent] = @clock.call
        w
      end

      def release
        @last_holder = @holder
        @holder = nil
      end
    end
  end
end
