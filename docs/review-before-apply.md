# Review before apply (`dry_run` → `preview_token`) and wire protocol 1

The SketchUp side of the contract that T3Lab Revit MCP set (its `docs/review-before-apply.md`, `Preview.cs`,
`PreviewTokens.cs`), with the additions every T3Lab host shares: text ids (`id`), `preview_fidelity`, `undo_name` and
`verify`. Code: `src/t3lab_sketchup_mcp/preview.rb` (tokens, argument hash, change list, verify),
`src/t3lab_sketchup_mcp/wire_auth.rb` (auth token), `Server#run` / `Server#run_preview` (`server.rb`), the observer in
`main.rb`, the bridge guard in `bridge/t3lab_sketchup_bridge.py` (`preview_guard`). Tests: `ruby tests/test_preview.rb`
and `python -I tests/smoke_bridge.py`, both on the fake SketchUp API in `tests/fake_sketchup.rb`.

## Wire protocol 1

The extension writes a random token (64 hex) to `%APPDATA%\T3LabSketchUp\auth_token` when it starts, or reuses the one
there, so every SketchUp window of the user has the same token. Every request line carries it as top-level `"auth"`.

- `health` without the right token answers only `{app, version, pid, port, protocol: 1, auth_required: true,
  authorized: false}`.
- Every other method without it: `{"error": {"code": -32001, "error_code": "unauthorized"}}`; nothing runs.
- `health` with it adds `protocol: 1`, `authorized: true`, `capabilities: ["dry_run"]` and
  `preview: {token_ttl_s: 900, tools: [...]}`.

The bridge and T3Lab Harness read the file for every request and never write it.

## Which tools

18 write tools take `dry_run` and `preview_token` (their `inputSchema` lists both): `create_box`, `create_face`,
`draw_edges`, `push_pull`, `create_group`, `place_component`, `create_text`, `transform_entities`, `copy_entities`,
`delete_entities`, `set_properties`, `set_attribute`, `create_tag`, `create_material`, `purge_unused`, `manage_tags`,
`manage_materials`, `edit_entities`.

Not the others: `eval_ruby` (any Ruby), `export_model`, `import_file`, `save_model`, `open_model`, `manage_components`
(write or reload files), `create_scene`, `manage_scenes` (views), `t3lab_agent_cursors`. `dry_run` or `preview_token`
sent to one of them is refused before anything runs (`dry_run_unsupported`, `nothing_ran: true`). Read tools ignore
them.

Rule for a preview tool: its whole change happens inside the call's one operation, and it never starts an operation of
its own (operations do not nest: a second `start_operation` closes the first, so the preview's `abort_operation` could
not undo it).

## 1. Preview: the tool's arguments plus `"dry_run": true`

`Server#run` opens `start_operation("T3Lab: <title> (preview)", true)`, runs the tool, reads what changed, then calls
`abort_operation`. Nothing stays in the model or the Undo list (`preview_fidelity: "executed"`). A preview is allowed
while the user paused AI changes on the Agent Cursors bar, and it never shows boxes on the model.

```json
{
  "changed": 1,
  "dry_run": true, "tool": "set_properties", "document": "House.skp",
  "changes": [
    {"id": "101", "category": "group", "name": "Wall A", "field": "material", "before": "Brick", "after": "Glass"},
    {"id": "101", "category": "group", "name": "Wall A", "field": "tag", "before": "Walls", "after": "Roof"},
    {"id": "tag:Roof", "category": "tag", "name": "Roof", "field": "exists", "before": false, "after": true}
  ],
  "changes_total": 3, "warnings": [], "errors": [],
  "effects": {"created": 1, "modified": 1, "deleted": 0},
  "can_apply": true, "preview_token": "pv1:<64 hex>", "expires_in_s": 900,
  "preview_fidelity": "executed", "undo_name": "T3Lab: Set properties",
  "note": "Nothing was changed: SketchUp ran the call and undid it. Ids of created entities are provisional."
}
```

- Entity rows: `id` is the persistent id as text. Fields: `name`, `tag`, `material`, `hidden`, `locked`, `text`,
  `position` (origin of a group / component), `bounds_min`, `bounds_max` (mm, `unit: "mm"`), and
  `attribute:<dictionary>/<key>`. `field: "exists"` `false → true` = created, `true → false` = erased.
- Rows for tags, materials and component definitions: `id` `tag:<name>`, `material:<name>`, `component:<name>`
  (fields `color`, `visible`, `alpha`, `texture`, `instances`).
- Which entities: the ones the call names (`ids`, `id`, `items[].id`) and the ones the tool reports as created or
  changed. Entities a tool changes without naming them (e.g. the entities on a renamed tag, faces made by `push_pull`
  inside the model root) are not listed; the tag / material rows still are.
- A call that would fail: one row in `errors` (`id: null`), `can_apply: false`, `preview_token: null`.
- After the abort the extension reads the named entities and the tags / materials / components again; if they differ
  from before, the answer says so in `warnings` and `can_apply` is false.
- `dry_run` wins over `preview_token` when both are sent (the token is not used up).

## 2. Apply: the same tool, the same arguments, plus `"preview_token"`

The token is redeemed first; then the call runs once as one undo step, `start_operation("T3Lab: <title>", true)` /
`commit_operation` (the undo item is `undo_name`). The answer is the tool's result plus `applied_preview: true`, its own
`changes`, `effects`, `undo_name` and

```json
"verify": {"checked": 3, "matched": 3, "mismatched": [], "outcome": "verified"}
```

`verify` reads every previewed row again (created entities by count, as their ids are new): `verified`, `partial`
(`mismatched` lists `{id, field, expected, actual}`, at most 200) or `not_checked`.

The token (`pv1:` + 64 random hex) is kept in the extension's memory only (a restart of SketchUp ends every token):

| Bound to / rule | Refused with `reason` |
|---|---|
| never issued, or SketchUp restarted | `unknown_token` |
| single use: applied, or refused once | `already_used` |
| 15 minutes | `expired` |
| the same tool | `other_tool` |
| the same model (`model.path`, or title + process while never saved; case ignored) | `other_document` |
| the same arguments: SHA-256 of the canonical JSON (keys lower-cased and sorted, nulls, `dry_run`, `preview_token`, `sketchup_port` left out, 1 = 1.0) | `arguments_changed` |
| the model did not change: (a) the change counter fed by a `ModelObserver` (`onTransactionCommit`, `onTransactionUndo`, `onTransactionRedo`; a model opened or created again starts a new generation), and (b) the fingerprint: SHA-256 of the touched entities' and names' current values, read again | `model_changed` |

The fingerprint only covers what the call touches ("checked: the objects this change touches"); the counter covers the
whole model, if SketchUp raises the events as expected.

```json
{"error_code": "stale_preview", "reason": "model_changed", "message": "Not applied: 'House.skp' changed since the preview. Nothing was changed.",
 "retryable": true, "nothing_ran": true, "hint": "Call the tool again with dry_run=true, show the new changes, then apply with the new preview_token."}
```

A call with neither switch runs as before.

## 3. The bridge guard

The bridge forwards `dry_run` or `preview_token` only to a SketchUp whose **live** `health` (sent with the token) lists
`"dry_run"` in `capabilities`, and pins the call to that SketchUp (no fail-over to another window). Otherwise:

- `dry_run: true` or a `preview_token` → `dry_run_unsupported` from the bridge, nothing sent (an extension 1.0.0 does not
  know the argument and would run the call as a plain write);
- `dry_run: false` → the key is dropped and the call runs;
- SketchUp busy (health does not answer in 2 s) → `sketchup_busy`, nothing sent, retry;
- the token file could not be read → `unauthorized`, nothing sent.

The bridge's `initialize` lists `capabilities.experimental["t3lab/reviewBeforeApply"]`, as the Revit bridge does.

## NEEDS VERIFICATION in SketchUp

CI runs the tests on a fake SketchUp API only. To test by hand in SketchUp 2021 and 2026 (Windows):

- [ASSUMPTION] `abort_operation` undoes everything the tool did in the open operation (entities, tags, materials,
  attributes, loaded definitions), leaves no Undo item, and erased entities are found again by persistent id afterwards.
- [ASSUMPTION] `ModelObserver#onTransactionCommit / onTransactionUndo / onTransactionRedo` fire for every operation,
  undo and redo, synchronously; the preview's own `abort_operation` is not reported as an undo after the preview
  returns (if it were, every apply would be refused with `model_changed`: a safe failure).
- [ASSUMPTION] `Model#add_observer` ignores a second add of the same observer.
- [ASSUMPTION] `%APPDATA%` is readable by the Windows user only, so `auth_token` is private.
- The change list of each of the 18 tools reads well; one apply is one item in Edit › Undo named "T3Lab: <title>".
