# T3Lab SketchUp MCP — extension SketchUp cho Claude và các AI app

Extension SketchUp (cùng họ với [T3Lab Revit MCP](https://github.com/thanhtranarch/t3lab_mcp-revit) và
[T3Lab CAD MCP](https://github.com/thanhtranarch/t3lab_mcp-cad)) cho phép Claude Desktop / Claude Code / ChatGPT /
Cursor / Copilot làm việc với **model đang mở trong SketchUp** qua Model Context Protocol.

- **Đọc:** `get_status`, `query_entities` (lọc type / tag / material / tên), `get_selection`, `get_entity_info`,
  `list_components`, `list_tags`, `list_materials`, `list_scenes`, `measure` (khoảng cách, diện tích m², thể tích m³), `screenshot`.
- **Dựng hình:** `create_box`, `create_face` (+ push/pull), `draw_edges`, `push_pull`, `create_group`, `place_component`
  (definition có sẵn hoặc file .skp), `create_text`, `create_tag`, `create_material`, `create_scene`.
- **Sửa / ghi đè / xoá:** `transform_entities`, `copy_entities`, `set_properties`, `set_attribute`, `edit_entities` (đảo mặt, làm mềm cạnh, ghi đè text), `delete_entities`, `purge_unused`;
  `manage_tags` (đổi tên, màu, xoá), `manage_materials` (đổi tên, thay thế, xoá), `manage_scenes` (bật, cập nhật, đổi tên, xoá),
  `manage_components` (đổi tên, đổi definition của instance, make unique, reload từ .skp, lưu ra .skp, xoá).
- **File:** `export_model` (skp copy, dae, obj, stl, fbx, dwg, dxf, ifc, png, jpg, pdf), `import_file`, `save_model`, `open_model`. Ghi đè file có sẵn chỉ khi `overwrite=true`.
- **Ruby:** `eval_ruby` (chỉ tier `experimental`, client có người ngồi xem).
- **Agent Cursors:** thanh `T3Lab Agent Cursors` trong SketchUp + `T3Lab Agent Bar` chung cho mọi T3Lab MCP (xem dưới).

Đơn vị: **mm, m², m³, độ** (giống Revit MCP). Entity gọi bằng **persistent id**. Mỗi thay đổi là **một bước Undo**.

## Cài đặt

```powershell
git clone https://github.com/thanhtranarch/t3lab_mcp-sketchup
powershell -ExecutionPolicy Bypass -File t3lab_mcp-sketchup\scripts\install.ps1
```

Script chép extension vào mọi `%APPDATA%\SketchUp\SketchUp 20xx\SketchUp\Plugins`, chép bridge vào
`%APPDATA%\T3LabSketchUp\`, rồi đăng ký server `t3lab-sketchup-mcp` cho các AI app tìm thấy (Claude Desktop, Claude Code,
Codex, Cursor, VS Code / Copilot, Gemini, Antigravity, Windsurf). Khởi động lại SketchUp.
Hoặc: `python scripts/package.py` → cài `dist/T3LabSketchUp.rbz` bằng Extension Manager.

Kiểm tra: `python -I %APPDATA%\T3LabSketchUp\bridge.py status` (exit 0 = SketchUp trả lời).
Trong SketchUp: **Extensions > T3Lab MCP > Status**.

Hỗ trợ SketchUp 2021–2026 (Windows). "Show on model" cần SketchUp 2023+ (Overlay API). **Chưa kiểm chứng trong SketchUp thật** —
test chạy server thật trên API SketchUp giả lập (`tests/fake_sketchup.rb`).

## Kiến trúc

| Phần | File | Ghi chú |
|---|---|---|
| Extension (Ruby) | `src/t3lab_sketchup_mcp.rb`, `src/t3lab_sketchup_mcp/` | TCP 127.0.0.1:**48920–48928**, một JSON mỗi dòng (cùng giao thức Revit / CAD MCP). SketchUp chạy Ruby trên một luồng và bỏ đói thread Ruby khi rảnh, nên không có thread: một `UI.start_timer` 50 ms bơm socket non-blocking. |
| Hàng đợi công bằng | `conductor.rb` | Cùng luật `Conductor.cs`: lane person trước task / auto, round robin theo agent, quá `queue_wait_s` → `sketchup_busy` (`nothing_ran`). Deadline tính từ `sent_at` của bridge (SketchUp chỉ đọc request khi tool đang chạy xong). |
| Tools | `tools.rb`, `registry.rb` | Thêm tool: `Registry.add(...)` rồi `ruby scripts/gen_tools_snapshot.rb`. |
| Xem trước rồi mới áp dụng | `preview.rb`, `wire_auth.rb` | `dry_run: true` chạy tool trong một operation rồi `abort_operation` (không còn gì trong model hay Undo), trả về danh sách thay đổi + `preview_token`; gọi lại với `preview_token` thì áp dụng đúng thay đổi đó, một lần, một bước Undo. Giao thức wire 1: token `%APPDATA%\T3LabSketchUp\auth_token`. Chi tiết: `docs/review-before-apply.md`. |
| Agent Cursors | `agent_cursors.rb`, `agent_bar.rb`, `ui/agent_bar.html`, `t3style.rb` | Màu, chữ, trạng thái giống `T3Style.cs`. |
| Bridge MCP stdio | `bridge/t3lab_sketchup_bridge.py` | Cùng khung bridge CAD: `--tier`, `--deny`, `--agent`, `--lane`, `--queue-wait`, `--audit`, CLI (`status`, `tools`, `help`, `call`, `cursors`, `bar`, `connect`, `verify`). |
| Agent Bar chung | `bridge/t3lab_agent_bar.py` | Cùng file trong 4 repo T3Lab MCP. |

## Agent Cursors và T3Lab Agent Bar

Bật bằng nút **Agent Cursors** trên toolbar `T3Lab MCP` (hoặc Extensions > T3Lab MCP > Agent Cursors). Thanh hiện:

- mỗi AI app (con trỏ màu riêng), goal + tasks (`t3lab_narrate`), việc đang chạy, số calls / changes;
- **RECENT**: 30 bước gần nhất, 6 dòng hiện, phần còn lại **cuộn** (vị trí cuộn được giữ khi có bước mới);
- **FILES**: mọi file agent đã làm việc (model đang mở, file export / import / component load — gắn nhãn `background`), 5 dòng hiện, còn lại cuộn;
- Show on model (khung màu quanh thứ AI tạo / sửa), Follow, Pause / Resume, Select changes, Replay, Clear.

`python -I %APPDATA%\T3LabSketchUp\bridge.py bar` mở **T3Lab Agent Bar**: một cửa sổ cuộn qua **mọi action và mọi file của
mọi T3Lab MCP** (Revit, AutoCAD, SketchUp, Archicad) trên máy, lọc theo app. Nguồn: `%APPDATA%\T3Lab*\activity.jsonl`
(tên tool, tên file, thời gian — không bao giờ ghi giá trị tham số). Thiết kế chung: `docs/agent-cursors-ui.md`.

## MCP Settings

Một cửa sổ nhỏ, bản gọn của MCP Control trong T3Lab Lite, giống hệt nhau ở 5 T3Lab MCP (`bridge/t3lab_mcp_settings.py`).
Mở bằng menu **Extensions › T3Lab MCP › MCP Settings**, nút **Settings** trên T3Lab Agent Bar, hoặc `python -I "%APPDATA%\T3LabSketchUp\bridge.py" settings`.

| Tab | Việc |
|---|---|
| **Connect** | *Connect all AI apps* · *Check* · *Remove* (chạy `bridge.py connect`, kết quả hiện ngay trong cửa sổ) · đoạn JSON `mcpServers` + *Copy* cho AI app khác |
| **Settings** | AI được làm gì: *Read only* / *Change* / *Everything* (= `--tier` read · trusted · experimental) · tool bị chặn (`--deny`) · thời gian chờ lượt tối đa (`--queue-wait`) · audit log |

Lưu ở `%APPDATA%\T3LabSketchUp\settings.json`, áp cho **mọi** AI app dùng SketchUp từ lệnh gọi kế tiếp (không cần restart AI app).
Cờ `--tier` / `--deny` hoặc biến `T3LABSKETCHUP_*` trong config của một AI app vẫn thắng cho app đó. Không có tool MCP nào đổi
được cài đặt này: chỉ người dùng (cửa sổ hoặc `bridge.py settings set tier=read deny=a,b queue_wait_s=60 audit=off`).
Python nhúng (embeddable) không có tkinter: khi đó cửa sổ mở `settings.json` trong Notepad.

## Chạy cùng các T3Lab MCP khác

Server `t3lab-sketchup-mcp`, cổng 48920–48928, `%APPDATA%\T3LabSketchUp`, biến môi trường `T3LABSKETCHUP_*`.
(Revit MCP: 48910–48918, CAD MCP: 48900–48908, Archicad MCP: dùng cổng JSON API 19723–19743 của Archicad.)

## Kiểm thử

```bash
ruby tests/test_conductor.rb
ruby tests/test_preview.rb
ruby scripts/gen_tools_snapshot.rb --check
python -I tests/smoke_bridge.py
python -I tests/test_register.py
python -I tests/test_settings.py
```

## Lịch sử

| Version | Nội dung |
|---|---|
| 1.0.0 | Bản đầu: extension Ruby 40 tool, bridge stdio, Agent Cursors (RECENT + FILES cuộn được), T3Lab Agent Bar. Version chung 1.0.0 cho mọi T3Lab MCP (Revit, CAD, SketchUp, Archicad, Tekla). |
