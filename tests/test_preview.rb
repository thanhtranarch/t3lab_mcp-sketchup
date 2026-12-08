# Review before apply (dry_run -> preview_token) and wire protocol 1, on the fake SketchUp API:
#   ruby tests/test_preview.rb
require_relative 'fake_sketchup'
require 'stringio'
include T3Lab::SketchUpMCP
$failed = 0
def check(label, ok, detail = '')
  puts((ok ? 'PASS ' : 'FAIL ') + label + (ok ? '' : "  -> #{detail.to_s[0, 600]}"))
  $failed += 1 unless ok
end

SERVER = Server.new(FakeHost)

def model
  Sketchup.active_model
end

def call(name, args)
  step = AgentCursors.begin_step(name, args, 'test#1')
  AgentCursors.granted(step)
  res = SERVER.run(name, JSON.parse(JSON.generate(args)), step)
  body = JSON.parse(res['content'][0]['text']) rescue res['content'][0]['text']
  [body, res['isError'] == true]
end

def row(body, id, field)
  body['changes'].find { |r| r['id'] == id.to_s && r['field'] == field }
end

# ---------------------------------------------------------------- canonical arguments
h = Preview::ArgsHash
check('hash: key case and order do not matter', h.of('IDS' => [1], 'tag' => 'A') == h.of('tag' => 'A', 'ids' => [1]))
check('hash: nulls and the preview switches are left out',
      h.of('ids' => [1], 'name' => nil, 'dry_run' => true, 'preview_token' => 'pv1:x', 'sketchup_port' => 48_920) == h.of('ids' => [1]))
check('hash: 1 and 1.0 match, "1" does not', h.of('a' => 1) == h.of('a' => 1.0) && h.of('a' => 1) != h.of('a' => '1'))
check('hash: other values differ', h.of('ids' => [1]) != h.of('ids' => [2]) && h.of('a' => 1.5) != h.of('a' => 1.25))
check('hash: nested keys canonical too', h.of('items' => [{ 'ID' => 1, 'text' => 'x' }]) == h.of('items' => [{ 'text' => 'x', 'id' => 1 }]))

# ---------------------------------------------------------------- registry and health
tools = Registry.list.map { |t| [t['name'], t] }.to_h
previewed = Registry.preview_tools
check('previews on 18 SketchUp write tools (+ the test tool)', (previewed - ['make_group']).length == 18, previewed)
check('a preview tool lists dry_run and preview_token',
      previewed.all? { |n| tools[n]['inputSchema']['properties'].key?('dry_run') && tools[n]['inputSchema']['properties'].key?('preview_token') })
check('no other tool lists them', (tools.keys - previewed).none? { |n| tools[n]['inputSchema']['properties'].key?('preview_token') })
check('no preview for files, code, scenes', (%w[eval_ruby export_model import_file save_model open_model create_scene manage_scenes manage_components] & previewed).empty?)
check('only write tools', previewed.all? { |n| Registry.get(n).kind == :write })
hl = SERVER.health
check('health: protocol 1, capability dry_run, the preview tools',
      hl['protocol'] == 1 && hl['capabilities'] == ['dry_run'] && hl['preview']['tools'] == previewed && hl['preview']['token_ttl_s'] == 900, hl)

# ---------------------------------------------------------------- dry run, then apply
model.ops.clear
args = { 'ids' => [101], 'tag' => 'Roof', 'material' => 'Glass' }
pv, err = call('set_properties', args.merge('dry_run' => true))
check('dry run: not an error, dry_run true, executed', !err && pv['dry_run'] == true && pv['preview_fidelity'] == 'executed', pv)
check('dry run: one preview operation, aborted', model.ops == [[:start, 'T3Lab: Set properties (preview)'], [:abort]], model.ops)
check('dry run: nothing changed in the model', model.data[:ents][101][:material] == 'Brick' && !model.data[:layers].key?('Roof'))
check('dry run: material row Brick -> Glass', (r = row(pv, 101, 'material')) && r['before'] == 'Brick' && r['after'] == 'Glass' && r['category'] == 'group', pv['changes'])
check('dry run: tag row Walls -> Roof', (r = row(pv, 101, 'tag')) && r['before'] == 'Walls' && r['after'] == 'Roof')
check('dry run: the new tag is a created row', (r = row(pv, 'tag:Roof', 'exists')) && r['before'] == false && r['after'] == true)
check('dry run: effects', pv['effects'] == { 'created' => 1, 'modified' => 1, 'deleted' => 0 }, pv['effects'])
check('dry run: can_apply, token pv1: + 64 hex, 15 min', pv['can_apply'] && pv['preview_token'] =~ /\Apv1:[0-9a-f]{64}\z/ && pv['expires_in_s'] == 900)
check('dry run: the tool result is there too', pv['changed'] == 1)
check('dry run: undo_name', pv['undo_name'] == 'T3Lab: Set properties')

model.ops.clear
ap, err = call('set_properties', args.merge('preview_token' => pv['preview_token']))
check('apply: one operation, committed', !err && model.ops == [[:start, 'T3Lab: Set properties'], [:commit]], [ap, model.ops])
check('apply: the model changed', model.data[:ents][101][:material] == 'Glass' && model.data[:ents][101][:layer] == 'Roof')
check('apply: applied_preview, undo_name, changes', ap['applied_preview'] == true && ap['undo_name'] == 'T3Lab: Set properties' && row(ap, 101, 'material'))
check('apply: verified', ap['verify']['outcome'] == 'verified' && ap['verify']['checked'] == 3 && ap['verify']['mismatched'].empty?, ap['verify'])

model.ops.clear
again, err = call('set_properties', args.merge('preview_token' => pv['preview_token']))
check('the token is single use: stale_preview already_used, nothing ran',
      err && again['error_code'] == 'stale_preview' && again['reason'] == 'already_used' && again['nothing_ran'] && model.ops.empty?, again)

def preview(name, args)
  pv, = call(name, args.merge('dry_run' => true))
  pv
end

pv = preview('set_properties', 'ids' => [102], 'hidden' => true)
r, err = call('set_properties', 'ids' => [102], 'hidden' => false, 'preview_token' => pv['preview_token'])
check('other arguments: arguments_changed', err && r['reason'] == 'arguments_changed' && model.data[:ents][102][:hidden] == false, r)
pv = preview('set_properties', 'ids' => [102], 'hidden' => true)
r, err = call('set_attribute', 'ids' => [102], 'hidden' => true, 'preview_token' => pv['preview_token'])
check('another tool: other_tool', err && r['reason'] == 'other_tool', r)
r, err = call('set_properties', 'ids' => [102], 'hidden' => true, 'preview_token' => 'pv1:' + '0' * 64)
check('a token never issued: unknown_token', err && r['reason'] == 'unknown_token', r)

pv = preview('set_properties', 'ids' => [102], 'hidden' => true)
model.user_edit { |d| d[:ents][101][:name] = 'Renamed by the person' }
model.ops.clear
r, err = call('set_properties', 'ids' => [102], 'hidden' => true, 'preview_token' => pv['preview_token'])
check('the person changed the model (observer): model_changed, nothing ran',
      err && r['reason'] == 'model_changed' && model.ops.empty? && model.data[:ents][102][:hidden] == false, r)

pv = preview('set_properties', 'ids' => [102], 'hidden' => true)
model.data[:ents][102][:name] = 'Changed without an event'
r, err = call('set_properties', 'ids' => [102], 'hidden' => true, 'preview_token' => pv['preview_token'])
check('a touched entity changed with no event: the fingerprint says model_changed', err && r['reason'] == 'model_changed', r)

pv = preview('set_properties', 'ids' => [102], 'hidden' => true)
model.data[:ents][101][:name] = 'Untouched entity'
r, err = call('set_properties', 'ids' => [102], 'hidden' => true, 'preview_token' => pv['preview_token'])
check('an untouched entity changed with no event: still applies (the fingerprint covers touched objects)', !err && r['applied_preview'], r)

clock = [0.0]
tk = Preview::Tokens.new(clock: -> { clock[0] })
t = tk.issue(Preview::Ticket.new(nil, 'x', 'h', 'k', 's'))
clock[0] = 901
check('tokens expire after 15 minutes', tk.redeem(t.token, 'x', 'h', 'k', 's')[0] == 'expired')
t = tk.issue(Preview::Ticket.new(nil, 'x', 'h', 'C:/A.skp', 's'))
check('the model key: other_document', tk.redeem(t.token, 'x', 'h', 'C:/B.skp', 's')[0] == 'other_document')
t = tk.issue(Preview::Ticket.new(nil, 'x', 'h', 'C:/A.skp', 's'))
check('the model key ignores case (Windows paths)', tk.redeem(t.token, 'x', 'h', 'c:/a.SKP', 's')[0].nil?)

pv = preview('set_properties', 'ids' => [102], 'hidden' => true)
Preview.model_opened(model)
r, err = call('set_properties', 'ids' => [102], 'hidden' => true, 'preview_token' => pv['preview_token'])
check('the model opened again: model_changed', err && r['reason'] == 'model_changed', r)

# ---------------------------------------------------------------- delete, create, attributes, tags
pv = preview('delete_entities', 'ids' => [102])
check('delete preview: exists true -> false, the entity is still there',
      (r = row(pv, 102, 'exists')) && r['before'] == true && r['after'] == false && model.data[:ents].key?(102), pv)
ap, = call('delete_entities', 'ids' => [102], 'preview_token' => pv['preview_token'])
check('delete apply: gone, verified', !model.data[:ents].key?(102) && ap['verify']['outcome'] == 'verified', ap)

n = model.data[:ents].length
pv = preview('make_group', 'name' => 'Box')
check('create preview: a created row with a provisional id, nothing stays',
      pv['effects']['created'] == 1 && pv['changes'].any? { |x| x['field'] == 'exists' && x['after'] == true } && model.data[:ents].length == n, pv)
ap, = call('make_group', 'name' => 'Box', 'preview_token' => pv['preview_token'])
check('create apply: made once, verified by count', model.data[:ents].length == n + 1 && ap['verify']['outcome'] == 'verified', ap)

pv = preview('set_attribute', 'ids' => [101], 'dictionary' => 'T3', 'key' => 'mark', 'value' => 'W1')
check('attribute row', (r = row(pv, 101, 'attribute:T3/mark')) && r['before'].nil? && r['after'] == 'W1', pv['changes'])

pv = preview('manage_tags', 'action' => 'rename', 'name' => 'Roof', 'new_name' => 'Roofs')
check('tag rename: the old tag goes, the new one comes, nothing stays',
      row(pv, 'tag:Roof', 'exists')['after'] == false && row(pv, 'tag:Roofs', 'exists')['after'] == true && model.data[:layers].key?('Roof'),
      pv['changes'])

# ---------------------------------------------------------------- refusals
model.ops.clear
pv, err = call('set_properties', 'ids' => [999], 'hidden' => true, 'dry_run' => true)
check('a call that would fail: errors, can_apply false, no token, rolled back',
      !err && pv['can_apply'] == false && pv['preview_token'].nil? && pv['errors'][0]['message'].include?('999') && model.ops.last == [:abort], pv)
r, err = call('update_entities', 'x' => 1, 'dry_run' => true)
check('dry_run on a write tool without preview: dry_run_unsupported, nothing ran',
      err && r['error_code'] == 'dry_run_unsupported' && r['nothing_ran'] && !r.key?('echo'), r)
r, err = call('update_entities', 'x' => 1, 'preview_token' => 'pv1:' + 'a' * 64)
check('preview_token on a write tool without preview: dry_run_unsupported', err && r['error_code'] == 'dry_run_unsupported' && r['message'].include?('preview_token'), r)
r, err = call('update_entities', 'x' => 1, 'dry_run' => false)
check('dry_run false on such a tool runs as before', !err && r['echo'] == { 'x' => 1, 'dry_run' => false }, r)
r, err = call('get_status', 'dry_run' => true)
check('read tools ignore dry_run', !err && r['model'] == 'House.skp', r)

AgentCursors.instance_variable_set(:@paused, true)
pv, err = call('set_properties', 'ids' => [101], 'hidden' => true, 'dry_run' => true)
check('paused: a preview still runs (it changes nothing)', !err && pv['can_apply'], pv)
r, err = call('set_properties', 'ids' => [101], 'hidden' => true, 'preview_token' => pv['preview_token'])
check('paused: the apply is refused', err && r['error_code'] == 'paused_by_user', r)
AgentCursors.instance_variable_set(:@paused, false)

pv = preview('set_properties', 'ids' => [101], 'hidden' => true)
r, err = call('set_properties', 'ids' => [101], 'hidden' => true, 'dry_run' => true, 'preview_token' => pv['preview_token'])
r2, err2 = call('set_properties', 'ids' => [101], 'hidden' => true, 'preview_token' => pv['preview_token'])
check('dry_run wins over preview_token, and the token is not used up', !err && r['dry_run'] && !err2 && r2['applied_preview'], [r, r2])

# ---------------------------------------------------------------- wire protocol 1
WireAuth.reset!
tok = WireAuth.token
check('auth token: 64 hex in %APPDATA%/T3LabSketchUp/auth_token', tok =~ /\A[0-9a-f]{64}\z/ && File.read(WireAuth.file).strip == tok)
WireAuth.reset!
check('auth token: a second start reuses the file (one token for every window)', WireAuth.token == tok)
Wire = Struct.new(:sock, :buffer, :closed)
def wire(line)
  c = Wire.new(StringIO.new, +'', false)
  SERVER.handle(c, JSON.generate(line))
  JSON.parse(c.sock.string)
end
h0 = wire('id' => 1, 'method' => 'health')
check('health without the token: who we are only, authorized false',
      h0['result']['authorized'] == false && h0['result']['protocol'] == 1 && h0['result']['app'] == 'T3LabSketchUp' && !h0['result'].key?('capabilities'), h0)
e0 = wire('id' => 2, 'method' => 'tools/list', 'auth' => 'f' * 64)
check('tools/list with a wrong token: unauthorized', e0['error']['code'] == -32_001 && e0['error']['error_code'] == 'unauthorized', e0)
h1 = wire('id' => 3, 'method' => 'health', 'auth' => tok)
check('health with the token: full, capabilities', h1['result']['authorized'] == true && h1['result']['capabilities'] == ['dry_run'], h1)
l1 = wire('id' => 4, 'method' => 'tools/list', 'auth' => tok)
check('tools/list with the token', l1['result']['tools'].any? { |x| x['name'] == 'set_properties' })

puts $failed.zero? ? 'ALL PASS' : "#{$failed} FAILED"
exit($failed.zero? ? 0 : 1)
