#!/bin/zsh
set -e -o pipefail

DEMO_DIR=${0:A:h:h}
SCENE=$1
PROMPT=$2
RULES=$3
case "$SCENE" in
  g) FILTER=filter-control.py; MCP_TOOLS=snapshot,act; THINKING=high ;;
  h) FILTER=filter-pixel.py; MCP_TOOLS=app,capture,act,drag; THINKING=medium ;;
  *) print -u2 -- "未知 Pi 场景：$SCENE"; exit 1 ;;
esac
PI_AGENT_DIR=${PI_CODING_AGENT_DIR:-$HOME/.pi/agent}

mkdir -p "$DEMO_DIR/out"
RUN_DIR=$(mktemp -d "$DEMO_DIR/out/pi.XXXXXXXX")
trap 'rm -rf -- "$RUN_DIR"' EXIT

mkdir "$RUN_DIR/.pi"
python3 -I - "$PI_AGENT_DIR" "$MCP_TOOLS" >"$RUN_DIR/.pi/mcp.json" <<'PY'
import json
from pathlib import Path
import sys

config_path = Path(sys.argv[1]).expanduser() / "mcp.json"
if not config_path.is_file():
    sys.exit(f"Pi 未配置 TranSnap MCP：{config_path}")

servers = json.loads(config_path.read_text(encoding="utf-8-sig"))["mcpServers"]
if "transnap" not in servers:
    sys.exit(f"Pi 未配置 TranSnap MCP：{config_path}")

overrides = {name: {"enabled": False} for name in servers if name != "transnap"}
overrides["transnap"] = {
    "exposure": "hidden",
    "toolExposure": {name: "direct" for name in sys.argv[2].split(",")},
}
json.dump({"mcpServers": overrides}, sys.stdout)
PY

TOOL_NAMES=${MCP_TOOLS//,/,mcp__transnap__}
print -r -- "pi › $PROMPT"

(
  cd "$RUN_DIR"
  pi -p --model openai-codex/gpt-6.2-astra --thinking "$THINKING" --mode json --no-session \
    --no-builtin-tools --no-extensions --extension builtin:mcp --no-skills \
    --no-prompt-templates --no-context-files --approve --offline \
    --tools "mcp__transnap__$TOOL_NAMES" --append-system-prompt "$RULES" -- "$PROMPT" \
    </dev/null 2>"$DEMO_DIR/out/$SCENE.err"
) | (
  cd "$DEMO_DIR"
  python3 -E -s -B "mcp/$FILTER"
)
