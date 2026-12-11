"""Assemble the T3Lab SketchUp MCP release: dist/T3LabSketchUp.rbz and dist/T3LabSketchUp.zip

    python scripts/package.py

T3LabSketchUp.rbz   the extension (Extension Manager > Install Extension): t3lab_sketchup_mcp.rb + t3lab_sketchup_mcp/
T3LabSketchUp.zip   T3LabSketchUp.rbz + T3LabSketchUp/bridge.py, t3lab_agent_bar.py, t3lab_mcp_settings.py, tools_snapshot.json, t3lab-host.json, register_mcp.py
                    + manifest.json {"name", "version", "rbz", "bridge"} (same shape as T3LabCAD.zip for T3Lab MCP Control)
Standard library only.
"""
import json
import os
import re
import sys
import zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "src")


def version():
    with open(os.path.join(SRC, "t3lab_sketchup_mcp.rb"), encoding="utf-8") as f:
        return re.search(r"VERSION = '([^']+)'", f.read()).group(1)


def build_rbz(dest):
    with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as z:
        z.write(os.path.join(SRC, "t3lab_sketchup_mcp.rb"), "t3lab_sketchup_mcp.rb")
        for folder, _, names in os.walk(os.path.join(SRC, "t3lab_sketchup_mcp")):
            for name in sorted(names):
                full = os.path.join(folder, name)
                z.write(full, os.path.relpath(full, SRC).replace(os.sep, "/"))
    return dest


def build(out_dir=None):
    out_dir = out_dir or os.path.join(ROOT, "dist")
    os.makedirs(out_dir, exist_ok=True)
    rbz = build_rbz(os.path.join(out_dir, "T3LabSketchUp.rbz"))
    dest = os.path.join(out_dir, "T3LabSketchUp.zip")
    with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED) as z:
        z.write(rbz, "T3LabSketchUp/T3LabSketchUp.rbz")
        z.write(os.path.join(ROOT, "bridge", "t3lab_sketchup_bridge.py"), "T3LabSketchUp/bridge.py")
        z.write(os.path.join(ROOT, "bridge", "t3lab_agent_bar.py"), "T3LabSketchUp/t3lab_agent_bar.py")
        z.write(os.path.join(ROOT, "bridge", "t3lab_mcp_settings.py"), "T3LabSketchUp/t3lab_mcp_settings.py")
        z.write(os.path.join(ROOT, "bridge", "tools_snapshot.json"), "T3LabSketchUp/tools_snapshot.json")
        z.write(os.path.join(ROOT, "bridge", "t3lab-host.json"), "T3LabSketchUp/t3lab-host.json")   # host descriptor (T3Lab Harness)
        z.write(os.path.join(ROOT, "scripts", "register_mcp.py"), "T3LabSketchUp/register_mcp.py")
        z.writestr("manifest.json", json.dumps({"name": "T3LabSketchUp", "version": version(),
                                                "rbz": "T3LabSketchUp/T3LabSketchUp.rbz", "bridge": "T3LabSketchUp/bridge.py"}, indent=2))
    return rbz, dest


if __name__ == "__main__":
    for path in build(sys.argv[1] if len(sys.argv) > 1 else None):
        print("{} ({} bytes)".format(path, os.path.getsize(path)))
