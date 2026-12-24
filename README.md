# T3Lab SketchUp MCP

> [!IMPORTANT]
> **This repository moved to [t3lab_mcp](https://github.com/thanhtranarch/t3lab_mcp), folder [`hosts/sketchup`](https://github.com/thanhtranarch/t3lab_mcp/tree/main/hosts/sketchup).** 1.3.0 is the last
> release here; new versions, issues and pull requests are there. An installed 1.2.4 gets 1.3.0 with its **Update** button.
> New install, every T3Lab MCP at once, in PowerShell:
>
> ```powershell
> irm https://github.com/thanhtranarch/t3lab_mcp/releases/latest/download/install.ps1 | iex
> ```

A SketchUp extension that lets **Claude Desktop, Claude Code, Codex (ChatGPT), Cursor, VS Code Copilot, Gemini CLI,
Antigravity and Windsurf** work with **the model open in SketchUp** over MCP. **Agent Cursors** show what each AI app is
doing, and **Pause** stops every change. Units are the same as T3Lab Revit MCP: **mm, m², m³, degrees**; entities by
**persistent id**; every change is **one Undo step**.

```
AI app ──stdio MCP──> bridge.py (%APPDATA%\T3LabSketchUp) ──TCP 127.0.0.1:48920-48928──> T3Lab MCP extension in SketchUp
```

| | |
|---|---|
| Supported | SketchUp 2021–2026 |
| MCP server | `t3lab-sketchup-mcp` |
| Ports | 48920–48928 |
| Data folder | `%APPDATA%\T3LabSketchUp` |
| Environment variables | `T3LABSKETCHUP_*` |
| Units | mm, m², m³, degrees; entities by persistent id |
| Tools | 42 (40 in SketchUp, 2 in the bridge) |

Part of the T3Lab MCP family. All five share one bridge design, MCP Connection, the T3Lab Agent Bar and version 1.2.4:

| App | Repository | How it reaches the app |
|---|---|---|
| Revit 2022–2027 | [t3lab_mcp-revit](https://github.com/thanhtranarch/t3lab_mcp-revit) | add-in |
| AutoCAD and Civil 3D 2022–2027 | [t3lab_mcp-cad](https://github.com/thanhtranarch/t3lab_mcp-cad) | add-in |
| SketchUp 2021–2026 | **this repository** | Ruby extension |
| Archicad 25+ | [t3lab_mcp-archicad](https://github.com/thanhtranarch/t3lab_mcp-archicad) | Archicad's JSON API + Tapir |
| Tekla Structures 2023–2026 | [t3lab_mcp-tekla](https://github.com/thanhtranarch/t3lab_mcp-tekla) | agent process (Tekla Open API) |

## What AI apps can do

- **Read:** the model and its counts, entities (filter by type / tag / material / name), the selection, entity details,
  components, tags, materials, scenes; measure distance, area (m²) and volume (m³); a screenshot of the view.
- **Model:** boxes, faces (with push / pull), edges, push / pull, groups, components (from the model or a .skp file), text, tags, materials, scenes.
- **Edit / delete:** move / rotate / scale, copy, properties (name, tag, material, hidden, locked), attributes, in-place edits
  (reverse faces, soften edges, change text), delete, purge; manage tags, materials, scenes and components (rename,
  replace, make unique, reload from .skp, save to .skp, delete).
- **View:** zoom to entities, select entities for you.
- **Files:** export (skp copy, dae, obj, stl, fbx, dwg, dxf, ifc, png, jpg, pdf), import, save, open. An existing file is
  overwritten only with `overwrite=true`.
- **Ruby:** `eval_ruby` runs Ruby with the full SketchUp API (tier `experimental` only).

## Install

```powershell
git clone https://github.com/thanhtranarch/t3lab_mcp-sketchup
powershell -ExecutionPolicy Bypass -File t3lab_mcp-sketchup\scripts\install.ps1
```

The script copies the extension into every `%APPDATA%\SketchUp\SketchUp 20xx\SketchUp\Plugins`, the bridge into
`%APPDATA%\T3LabSketchUp\`, and registers `t3lab-sketchup-mcp` with the AI apps it finds. No build step: the extension is
Ruby. **Restart SketchUp** (it loads extensions at start).

Options: `-Clients claude-desktop,cursor` (some apps only) · `-SkipExtension` · `-NoRegister` · `-Python <path>`.
Or: `python scripts/package.py` → install `dist/T3LabSketchUp.rbz` with **Extension Manager › Install Extension**, then run
the script with `-SkipExtension` for the bridge and the AI apps.

Check: `python -I "%APPDATA%\T3LabSketchUp\bridge.py" status` (exit 0 = SketchUp answers), or **Extensions › T3Lab MCP › Update** in SketchUp (its answer shows the server's status).

## Connect AI apps

The installer adds the server `t3lab-sketchup-mcp` to every AI app it finds on this PC: Claude Desktop, Claude Code, Codex (ChatGPT), Cursor, VS Code (Copilot), Gemini CLI, Windsurf and Antigravity. It backs up each config file first and leaves other servers alone. Restart each AI app afterwards (Claude Desktop: tray icon › **Quit**, then open it again).

To connect again, check or remove later:

- **MCP Connection › Connect** (see [MCP Connection](#mcp-connection))
- `python -I "%APPDATA%\T3LabSketchUp\bridge.py" connect [--check [--json]] [--remove] [--clients=a,b] [--dry-run] [--force]`

Any other MCP client: add this entry to its MCP config (**MCP Connection › Connect › Copy config** gives it with the real paths of this PC):

```json
{
  "mcpServers": {
    "t3lab-sketchup-mcp": {
      "command": "C:\\path\\to\\python.exe",
      "args": ["-I", "C:\\Users\\<you>\\AppData\\Roaming\\T3LabSketchUp\\bridge.py"]
    }
  }
}
```

## In SketchUp

The extension adds the **Extensions › T3Lab MCP** menu and a **T3Lab MCP** toolbar with the same three items, in this order
(the same as the Revit and AutoCAD ribbons; icons ink + T3Lab orange). The MCP server starts with SketchUp.

| Menu item / toolbar | What it does |
|---|---|
| **Agent Cursors** | Shows or hides the AI activity bar |
| **MCP Connection** | [MCP Connection](#mcp-connection): connect the AI apps with one button, their status; **Details**: the server's status and **Open log folder** (Python from `python.txt`, written by the installer, or from PATH) |
| **Update** | A newer release on GitHub: asks *Update to X.Y.Z? (installed A.B.C)*, and only on **Yes** downloads it (SHA-256 checked) and installs it for your user in a console window; restart SketchUp afterwards. Nothing newer, no release, or offline: restarts the MCP server and says *You have the latest version (A.B.C). MCP server reloaded.* / *Couldn't check for updates (offline). MCP server reloaded.* with the server's status |

Where the items of 1.1.0 and before went: **Start server** / **Stop server** - the server starts with SketchUp, **Update**
restarts it, **Pause** on the Agent Cursors bar stops AI changes; **Status** - MCP Connection › **Details** and the Update answer.

| Part | File | Notes |
|---|---|---|
| Extension (Ruby) | `src/t3lab_sketchup_mcp.rb`, `src/t3lab_sketchup_mcp/` | TCP 127.0.0.1:48920–48928, one JSON object per line (the same wire as the Revit / CAD MCPs). SketchUp runs Ruby on one thread and starves Ruby threads while idle, so there are none: a 50 ms `UI.start_timer` pumps non-blocking sockets. |
| Fair queue | `conductor.rb` | The rules of `Conductor.cs`: lane person before task / auto, round robin per agent, past `queue_wait_s` → `sketchup_busy` (`nothing_ran`). The deadline counts from the bridge's `sent_at` (SketchUp reads a request only after the running tool ends). |
| Tools | `tools.rb`, `manage_tools.rb`, `registry.rb` | A new tool: `Registry.add(...)`, then `ruby scripts/gen_tools_snapshot.rb`. |
| Review before apply | `preview.rb`, `wire_auth.rb` | `dry_run: true` runs the tool in one operation, then `abort_operation` (nothing stays in the model or in Undo), and answers with the list of changes plus a `preview_token`. Calling again with `preview_token` applies exactly that change, once, as one Undo step. Wire protocol 1: token in `%APPDATA%\T3LabSketchUp\auth_token`. Details: `docs/review-before-apply.md`. |
| Agent Cursors | `agent_cursors.rb`, `agent_bar.rb`, `ui/agent_bar.html`, `t3style.rb` | Colours, words and states as `T3Style.cs`. |
| Bridge (MCP stdio) | `bridge/t3lab_sketchup_bridge.py` | The same bridge skeleton as the CAD / Revit MCPs. |

## MCP Connection

A small window, the same file in all five T3Lab MCPs (`bridge/t3lab_mcp_settings.py`): a short version of MCP Control in T3Lab Lite. Open it from **Extensions › T3Lab MCP › MCP Connection**, the **MCP Connection** button of the T3Lab Agent Bar, or `python -I "%APPDATA%\T3LabSketchUp\bridge.py" settings`.

| Tab | What it does |
|---|---|
| **Connect** | One row per AI app found on this PC (Claude Desktop + Claude Code are one *Claude* row) with its state: *Connected* (read back from its file), *Update* (old bridge path, missing Python or no `-I`), *Connect*, *Retry* with the reason. *Connect all* · *Remove all* · *Check again* run `register_mcp.py` and read every file again; your own args, env and other servers are kept, each file is backed up first (newest 3 kept). *Details*: each app's config file(s), its state and what the last run wrote there. *Copy config* (*Show* to read it): the `mcpServers` JSON for other AI apps |
| **Settings** | What AI apps may do: *Read only* / *Change* / *Everything* (= `--tier` read · trusted · experimental) · blocked tools (`--deny`) · longest wait for a turn (`--queue-wait`) · audit log |

Saved in `%APPDATA%\T3LabSketchUp\settings.json`. Every AI app that uses SketchUp applies it from its next call: no restart. A `--tier` / `--deny` flag or a `T3LABSKETCHUP_*` variable in one AI app's config still wins for that app. No MCP tool can change these settings, only you: the window, or `bridge.py settings set tier=read deny=a,b queue_wait_s=60 audit=off`. The embeddable Python has no tkinter: there the window opens `settings.json` in Notepad instead.

**Theme** (Settings tab; the T3Lab Agent Bar uses it too): *Auto* follows SketchUp, which is light on Windows; Night while SketchUp is closed and on a Mac; *Night* or *Paper* picks one (`bridge.py settings set theme=paper`). The colours are T3 Lattice, the design system of T3Lab Harness. On the cursors, orange marks an AI app from outside T3Lab and cyan marks T3Lab Harness; two agents at once never share a colour.

**Windows on ARM**: the extension runs inside SketchUp. The bridge, MCP Connection and the Agent Bar run on the Python 3 you install, ARM64 included.

## Agent Cursors and the T3Lab Agent Bar

Turn it on with **Agent Cursors** on the `T3Lab MCP` toolbar (or **Extensions › T3Lab MCP › Agent Cursors**). The bar shows:

- each AI app (its own cursor colour), goal + tasks (`t3lab_narrate`), the running action, calls / changes;
- **RECENT**: the last 30 steps, 6 rows shown, the rest **scrolls** (the scroll position stays when a new step arrives);
- **FILES**: every file an agent worked on (the open model, exported / imported files, loaded components; labelled `background`), 5 rows shown, the rest scrolls;
- **Show on model** (a coloured frame around what an AI app creates or changes; SketchUp 2023+, Overlay API), **Follow**,
  **Pause / Resume**, **Select changes**, **Replay**, **Clear**.

**T3Lab Agent Bar** (`python -I "%APPDATA%\T3LabSketchUp\bridge.py" bar`) is one window for all five T3Lab MCPs on this PC: every step and every file of every AI app, scrollable, filtered by app, with **MCP Connection** and Pause / Resume. It reads `%APPDATA%\T3Lab*\activity.jsonl` (tool names, file names and times; never argument values). Shared design: [`docs/agent-cursors-ui.md`](docs/agent-cursors-ui.md).

## Tools

| Group | Tools |
|---|---|
| State | `get_status`, `t3lab_narrate`, `agent_cursors` (status · on · pause) |
| Read | `query_entities` (filter by type / tag / material / name; `deep=true` for the whole model), `get_selection`, `get_entity_info`, `list_components`, `list_tags`, `list_materials`, `list_scenes`, `measure` (distance, area m², length, volume m³) |
| View | `screenshot`, `zoom`, `select_entities` |
| Create | `create_box`, `create_face` (+ push / pull), `draw_edges`, `push_pull`, `create_group` (or explode), `place_component` (a definition in the model or a .skp file), `create_text`, `create_tag`, `create_material`, `create_scene` |
| Edit / delete | `transform_entities`, `copy_entities`, `set_properties`, `set_attribute`, `edit_entities` (reverse faces, soften edges, change text), `delete_entities`, `purge_unused` |
| Manage | `manage_tags` (rename, colour, delete), `manage_materials` (rename, replace, delete), `manage_scenes` (activate, update, rename, delete), `manage_components` (rename, swap an instance's definition, make unique, reload from .skp, save to .skp, delete) |
| Files | `export_model` (skp copy, dae, obj, stl, fbx, dwg, dxf, ifc, png, jpg, pdf), `import_file`, `save_model`, `open_model` |
| **Ruby** | **`eval_ruby`**: Ruby with the full SketchUp API, for anything no tool covers (tier `experimental` only) |
| Bridge | `list_sketchup_instances`, `switch_sketchup_instance` (several SketchUps at once; one port each, 48920–48928) |

### Example requests

| You say | The AI app uses |
|---|---|
| "What is in this model? Count groups, components and materials" | `get_status` → `query_entities` |
| "Make a 6 × 4 × 3 m box as a group on tag 'Massing'" | `create_tag` → `create_box` → `set_properties` |
| "Paint the selected faces with a new material #D9C9A3" | `get_selection` → `create_material` → `set_properties` |
| "Copy this column 5 times, 6000 apart" | `copy_entities count=5 offset=[6000,0,0]` |
| "Save a scene for each tag and export the view to PNG" | `create_scene` → `export_model format=png` |
| "Delete unused components and materials" | `purge_unused` |

## Commands: menu and toolbar, command line, MCP tools

Everything you can do in SketchUp also works from a shell (`B` = `python -I "%APPDATA%\T3LabSketchUp\bridge.py"`) and, except what only you may do, from an AI app over MCP.

| Action | SketchUp (Extensions › T3Lab MCP) | Command line | MCP tool |
|---|---|---|---|
| Start the server | (starts with SketchUp) · Update | — (`B status` says whether it runs) | — |
| Agent Cursors | Agent Cursors (menu, toolbar) | `B cursors status\|on\|pause` | `agent_cursors` (status · on · pause) |
| Turn Agent Cursors off · Resume | buttons on the bar / menu | — (you only) | — (you only) |
| Connect AI apps | MCP Connection › Connect | `B connect [--check [--json]] [--remove]` | — |
| MCP Connection | MCP Connection | `B settings` (window) · `B settings show` · `B settings set tier=read ...` | — (you only) |
| Status | MCP Connection › Details · Update | `B status` | `get_status` |
| Update to the latest version | Update | `B update` (asks) · `B update --check` | — (you only) |
| Any tool | — | `B call <tool> --param=value` | the tool itself |
| Check exported files | — | `B verify <file\|folder> --expect=N` | — |

Turning Agent Cursors off and Resume are yours only: an AI app may not hide its work or lift your Pause.

## Command line (CLI)

```
B help                                              # every command
B tools face                                        # tools matching a word
B help create_box                                   # parameters: type, required, choices
B call query_entities --out=tsv --pick=id,type,tag  # one row per item, readable in Excel / awk
B verify "D:\Export" --ext=png,dae --expect=12      # exported files exist, are not empty, have the right format

```

Same path as MCP: tier, audit, queue; Agent Cursors shows "cli". `--port=<n>` picks one SketchUp (`B status` lists them). Exit codes: 0 done · 1 the tool or SketchUp refused or failed (`error_code`) · 2 wrong command or arguments (nothing ran).

## Several AI apps at once · bridge options

SketchUp runs one call at a time. The extension queues calls fairly (`conductor.rb`, the rules of `Conductor.cs`): a person
chatting goes before autonomous agents, then round robin per agent, so one busy agent does not block the others. A call that cannot start within `queue_wait_s` (default 45 s) does **not** run and returns `{"error_code": "sketchup_busy", "nothing_ran": true, "retry_after_s": …, "running": {…}}`, so nothing changes after the AI app has given up.

Add these to the `args` of `t3lab-sketchup-mcp` in an AI app's config, or set the variables (own `T3LABSKETCHUP_` prefix: the `T3LAB_*` variables of T3Lab pyRevit do not affect it):

| Option | Variable | What it does |
|---|---|---|
| `--tier=read` · `trusted` · `experimental` | `T3LABSKETCHUP_TIER` | `read`: read tools only · `trusted` (default): also tools that change the model or write files · `experimental`: also `eval_ruby`. A tool above the tier is hidden and refused (`tier_denied`) before it reaches SketchUp |
| `--deny=a,b` | `T3LABSKETCHUP_DENY` | Turn some tools off for this AI app (`tool_denied`) |
| `--agent=<name>` | `T3LABSKETCHUP_AGENT` | Name shown on Agent Cursors and the Agent Bar (default: the AI app's name) |
| `--lane=person` · `task` · `auto` | `T3LABSKETCHUP_LANE` | Queue order (autonomous bots: `auto`). Order only, no rights |
| `--queue-wait=45` | `T3LABSKETCHUP_QUEUE_WAIT_S` | Longest wait for a turn, in seconds |
| `--audit=0` | `T3LABSKETCHUP_AUDIT=0` | Turn off the log `%APPDATA%\T3LabSketchUp\audit\<date>.jsonl` (one line per call: agent, tool, ok / error_code, time; never arguments) |

Errors an AI app acts on are JSON `{error_code, message, retryable, nothing_ran, hint}`: `sketchup_busy`, `paused_by_user` (extension); `tier_denied`, `tool_denied`, `sketchup_not_running`, `timeout`, `bridge_error` (bridge).

## Running beside other T3Lab tools

Every T3Lab MCP can run on the same PC, and T3Lab (pyRevit) too. Nothing is shared but the T3Lab Agent Bar, which reads every `activity.jsonl`; Connect only writes or removes its own server entry.

| | MCP server | Ports | Data folder | Environment variables |
|---|---|---|---|---|
| T3Lab Revit MCP | `t3lab-revit-mcp` | 48910–48918 | `%APPDATA%\T3LabRevit` | `T3LABREVIT_*` |
| T3Lab CAD MCP | `t3lab-cad-mcp` | 48900–48908 | `%APPDATA%\T3LabCAD` | `T3LABCAD_*` |
| T3Lab SketchUp MCP | `t3lab-sketchup-mcp` | 48920–48928 | `%APPDATA%\T3LabSketchUp` | `T3LABSKETCHUP_*` |
| T3Lab Archicad MCP | `t3lab-archicad-mcp` | Archicad's JSON API, 19723–19743 | `%APPDATA%\T3LabArchicad` | `T3LABARCHICAD_*` |
| T3Lab Tekla MCP | `t3lab-tekla-mcp` | 48930–48938 | `%APPDATA%\T3LabTekla` | `T3LABTEKLA_*` |
| T3Lab (pyRevit, t3lab-revit-api) | `t3lab-revit` | 48884–48894 | `%APPDATA%\T3LabAI` | `T3LAB_*` |

## Safety

- The extension listens on `127.0.0.1` only.
- Every change is one Undo step in SketchUp.
- **Pause** refuses every tool that changes the model or writes files; read tools still run. Only you resume.
- The tier decides what an AI app may do (MCP Connection); `eval_ruby` needs `experimental`.

- `eval_ruby` needs the tier `experimental` and an AI app with a person watching.
- `export_model` and `save_model` overwrite an existing file only with `overwrite=true`.

## Build and test

No build step: the extension is Ruby (2.7+, SketchUp 2021–2026). Package: `python scripts/package.py` → `dist/T3LabSketchUp.rbz`.
After adding or changing a tool: `ruby scripts/gen_tools_snapshot.rb`.

Tests (no SketchUp needed: the server runs against a fake SketchUp API, `tests/fake_sketchup.rb`):

```bash
ruby tests/test_conductor.rb
ruby tests/test_preview.rb
ruby scripts/gen_tools_snapshot.rb --check
python -I tests/smoke_bridge.py
python -I tests/test_register.py
python -I tests/test_settings.py
```

CI (`.github/workflows/ci.yml`) also runs `ruby -wc` on every .rb file and `python scripts/package.py`. Notes for agents
changing the code: [`AGENTS.md`](AGENTS.md).

## Troubleshooting

| Symptom | What to do |
|---|---|
| The AI app says SketchUp is not reachable | Open SketchUp; **Extensions › T3Lab MCP › MCP Connection › Details** must show the port. No T3Lab MCP menu → run `scripts/install.ps1` again and restart SketchUp |
| The AI app does not list the server | Quit the AI app fully and open it again (Claude Desktop: tray icon › Quit). `bridge.py connect --check` shows which apps are connected |
| `sketchup_busy` | Another AI app is using SketchUp (see `running`), or SketchUp shows a dialog. Nothing ran; the AI app tries again after `retry_after_s` |
| `paused_by_user` | You paused AI changes: **Resume** on the Agent Cursors bar |
| `tier_denied` / `tool_denied` | The tool is above the tier or blocked: **MCP Connection › Settings**, or the flags in that AI app's config |
| *Show on model* draws nothing | It needs SketchUp 2023+ (Overlay API) |
| Logs | `%APPDATA%\T3LabSketchUp\addin.log` |

## Status

**NEEDS VERIFICATION in SketchUp:** the tests run the real server on a fake SketchUp API (`tests/fake_sketchup.rb`), not
inside SketchUp. Supported: SketchUp 2021–2026 on Windows.

## Version history

| Version | Changes |
|---|---|
| 1.2.0 | Settings renamed **MCP Connection**: one Connect press per AI app, with the app's logo and the result of writing its config; rounded window. Ribbon/toolbar: **Agent Cursors**, **MCP Connection**, **Update** (Start / Stop removed: the server starts with the app). **Update** checks GitHub for a newer release and installs it for this user (otherwise reloads the MCP server). Agent Cursors: new cursor look, smoother gestures, labels when zoomed out. |
| 1.2.1 | Agent Cursors bar keeps its buttons when made smaller; titles shown once (caption only); a theme picked in MCP Connection applies and saves at once, and the in-app bars follow it; new T3Lab caption icon; MCP Connection is one layer (cards only). |
| 1.2.2 | The full "Agent Cursors" heading is back beside the T3Lab wordmark in the Agent Bar (Archicad, Tekla) and the SketchUp bar (the AutoCAD palette keeps it in the caption only); the Revit Agent Cursors card has a 1 px edge and a soft shadow again. |
| 1.2.3 | Rounded buttons are drawn smooth (no jagged corners) in MCP Connection and the Agent Bar; new ribbon / toolbar icons in ink + T3Lab orange (Agent Cursors, MCP Connection, Update), light and night sets. |
| 1.2.4 | **Update** works without closing the app: press Update, then reopen the app (AutoCAD: the loader is named after its build, so the new one is copied next to the locked one; Revit: the locked loader is renamed aside). Update remembers the installed build, so a release rebuilt under the same version is offered again. Agent Bar buttons and heading show their icons. |
| 1.1.0 | Default tier `trusted`: `eval_ruby` now needs tier `experimental` (a tier already saved in MCP Connection is kept). Wire protocol 1 and review before apply (`dry_run` / `preview_token`). Release workflow: a push to `main` no longer replaces the files of a version that is already published (run the workflow by hand for that). |
| 1.0.0 | First release, version 1.0.0 for every T3Lab MCP (Revit, CAD, SketchUp, Archicad, Tekla): Ruby extension with 40 tools, stdio bridge + CLI, fair queue (`sketchup_busy`), Agent Cursors (RECENT + FILES, scrolling), T3Lab Agent Bar, MCP Settings. |

## License

© T3Lab
