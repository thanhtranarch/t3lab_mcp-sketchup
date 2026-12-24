# AGENTS.md — T3Lab SketchUp MCP

**This repository moved to [t3lab_mcp](https://github.com/thanhtranarch/t3lab_mcp) (`hosts/sketchup`): change the code there, not here.** Only the last release
(`.github/workflows/last-release.yml`) is kept here, for copies up to 1.2.4 that still ask this repository for updates.

| Part | Path | Notes |
|---|---|---|
| Extension | `src/t3lab_sketchup_mcp.rb`, `src/t3lab_sketchup_mcp/` | Ruby 2.7+ (SketchUp 2021–2026). No Ruby threads: `UI.start_timer` pumps non-blocking sockets (`server.rb`). |
| Fair queue | `src/t3lab_sketchup_mcp/conductor.rb` | Same order as `Conductor.cs` in t3lab_mcp-revit / t3lab_mcp-cad. Pure Ruby: `ruby tests/test_conductor.rb`. |
| Tools | `src/t3lab_sketchup_mcp/tools.rb` | `Registry.add(name, title, description, kind:, action:, props:, required:)`. mm, m², m³, degrees; entities by persistent id. |
| Agent Cursors | `agent_cursors.rb`, `agent_bar.rb`, `ui/agent_bar.html`, `t3style.rb` | Words / colours = `T3Style.cs`. RECENT keeps FEED_SIZE (30), FILES FILES_MAX (30); both scroll. |
| Review before apply | `preview.rb`, `wire_auth.rb`, `docs/review-before-apply.md` | `dry_run` → `preview_token` on tools added with `preview: true` (write, one operation, no file, no own `start_operation`). Wire protocol 1: `auth` token in `%APPDATA%\T3LabSketchUp\auth_token`. `ruby tests/test_preview.rb`. |
| Bridge | `bridge/t3lab_sketchup_bridge.py` | Standard library only, Python 3.8+, runs with `-I`. Shared skeleton with the CAD / Revit bridges. |
| Agent Bar | `bridge/t3lab_agent_bar.py`, `bridge/t3lab_mcp_settings.py` + `tests/test_settings.py` | Same file in all five T3Lab MCP repos; reads every `%APPDATA%\T3Lab*\activity.jsonl`. |

Rules:
- After adding or changing a tool: `ruby scripts/gen_tools_snapshot.rb`.
- Gates (CI): `ruby -wc` on every .rb, `ruby tests/test_conductor.rb`, `ruby tests/test_preview.rb`, `ruby scripts/gen_tools_snapshot.rb --check`,
  `python -I tests/smoke_bridge.py`, `python -I tests/test_register.py`, `python -I tests/test_settings.py`, `python scripts/package.py`.
- Error results an agent acts on are JSON `{error_code, message, retryable, nothing_ran, hint}`: `sketchup_busy`,
  `paused_by_user`, `stale_preview`, `dry_run_unsupported`, `unauthorized` (extension); `tier_denied`, `tool_denied`, `sketchup_not_running`, `timeout`, `bridge_error`, `dry_run_unsupported` (bridge guard: never sends `dry_run` / `preview_token`
  to a SketchUp whose live health does not list `dry_run`).
- `bridge/t3lab-host.json` is the host descriptor T3Lab Harness reads (ports, health app, data folder, server name, `--agent` / `--lane` variables, execute tools). It ships in the release zip and next to `bridge.py`. Change it with the bridge constants it mirrors: `python -I tests/test_host_descriptor.py` (CI) checks they match. `tests/test_host_descriptor.py` is the same file in all five repos.
- Shared across the T3Lab MCPs (change together): `T3Style` words / colours, the activity block in the bridge,
  `bridge/t3lab_agent_bar.py`, `bridge/t3lab_mcp_settings.py` + `tests/test_settings.py`, `docs/agent-cursors-ui.md`, the cursor-on-model numbers and `T3Style.layout` (= `CursorLayout.cs`, `cursor_layout()`; `tests/cursor_layout_cases.json`, `tests/test_cursor_layout.rb` / `.py`, docs §8), the version (1.2.4 for every T3Lab MCP).
- Nothing here is verified inside SketchUp by CI. Say "NEEDS VERIFICATION in SketchUp" for behaviour you could not run.
