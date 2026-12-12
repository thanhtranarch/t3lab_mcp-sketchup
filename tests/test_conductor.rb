# The fair queue and Agent Cursors bookkeeping, no SketchUp:  ruby tests/test_conductor.rb
require_relative 'fake_sketchup'
include T3Lab::SketchUpMCP
$failed = 0
def check(label, ok, detail = '')
  puts((ok ? 'PASS ' : 'FAIL ') + label + (ok ? '' : "  -> #{detail}"))
  $failed += 1 unless ok
end

t = [0.0]
c = Conductor.new(-> { t[0] })
a1 = c.enqueue('auto#1', 'x', 'auto', 45, nil)
p1 = c.enqueue('claude#1', 'x', 'person', 45, nil)
check('a person goes before an autonomous agent that came first', c.take.equal?(p1))
c.release
t[0] = 31.0
check('an auto call ages up (one class per 15 s) and runs', c.take.equal?(a1))
c.release
x1 = c.enqueue('A', 'x', 'person', 45, nil)
x2 = c.enqueue('A', 'y', 'person', 45, nil)
y1 = c.enqueue('B', 'z', 'person', 45, nil)
check('first come first', c.take.equal?(x1)); c.release
check('round robin: B before A\'s second call', c.take.equal?(y1)); c.release
check('then A', c.take.equal?(x2)); c.release
late = c.enqueue('C', 'w', 'person', 5, nil)
t[0] += 6
check('past its deadline: expired, never run', c.expired == [late] && c.take.nil?)

ac = AgentCursors
ac.reset
s = ac.begin_step('get_status', {}, 'claude-desktop#11')
ac.granted(s)
ac.end_step(s, true, nil)
check('a step lands in RECENT with the open model as its file', ac.feed.length == 1 && ac.files.map(&:name) == ['House.skp'])
40.times do |i|
  st = ac.begin_step('update_entities', { 'ids' => [1, 2] }, 'cursor#12')
  ac.granted(st)
  st.files << ["C:/out/export_#{i}.dae", true]
  ac.end_step(st, true, nil)
end
check('RECENT keeps FEED_SIZE steps (older ones scroll, then drop)', ac.feed.length == T3Style::FEED_SIZE, ac.feed.length)
check('FILES keeps FILES_MAX files, newest first', ac.files.length == T3Style::FILES_MAX, ac.files.length)
v = ac.snapshot
check('background files are marked', v['files'].count { |f| f['background'] } == T3Style::FILES_MAX - 1, v['files'].first(2))
check('the open model is not background', v['files'].any? { |f| f['name'] == 'House.skp' && !f['background'] })
check('two apps are two agents with their colours', v['agents'].map { |a| a['name'] }.sort == %w[Claude Cursor])
check('bar rows: 6 steps and 5 files show, the rest scroll', v['feed_shown'] == 6 && v['files_shown'] == 5)
colors = v['agents'].to_h { |a| [a['name'], a['color']] }
check('agent colour = T3Style.cs (an external app is orange #D2681A)', colors['Claude'] == T3Style::EXTERNAL)
check('two agents at once never share a colour (Cursor gets a spare)', colors['Cursor'] != colors['Claude'] && T3Style::SPARE.include?(colors['Cursor']))
check('T3Lab Harness is cyan, no name is grey', T3Style.agent('t3lab-harness') == ['T3Lab Harness', T3Style::HARNESS] && T3Style.agent('')[1] == T3Style::NEUTRAL)
check('StableHash = C# (spare colour of an extra chat)', T3Style.extra('foo-ai', 2) == T3Style::SPARE[(T3Style.stable_hash('foo-ai') + 2) % 5])
ac.clear
check('Clear forgets steps and files', ac.feed.empty? && ac.files.empty?)
puts $failed.zero? ? 'ALL PASS' : "#{$failed} FAILED"
exit($failed.zero? ? 0 : 1)
