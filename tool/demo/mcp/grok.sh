#!/bin/zsh
D=${0:A:h:h}
mkdir -p "$D/out/grokcwd"
P='在「文本编辑」打开的文档末尾补两行：「- Record the demo」和「- Review the README」，然后全选并加粗。'
print "grok › $P"
cd "$D/out/grokcwd"
grok -p "$P" -m grok-4.7 --no-memory --no-subagents --no-plan --disable-web-search --max-turns 12 --tools "use_tool,search_tool" --rules 'Call MCP tools directly through use_tool with qualified names: transnap__find, transnap__snapshot, transnap__click, transnap__type_text, transnap__press_key. The app argument must be exactly 文本编辑 (never translate it). Always pass app "文本编辑" or a ref that came from it. Start with transnap__find app "文本编辑" role "AXTextArea". To append, press cmd+down (app TextEdit) first, then type_text with the ref. Never use any other tool or app, never request screenshots, never save or close. If a call is refused, stop. Finish with one short Chinese sentence.' --deny "Bash" --deny "Edit" --deny "Write" --deny "MCPTool(transnap__list_windows)" --deny "MCPTool(transnap__list_displays)" --deny "MCPTool(transnap__capture_screen)" --deny "MCPTool(transnap__capture_rect)" --deny "MCPTool(transnap__capture_window)" --output-format streaming-json </dev/null 2>"$D/out/g.err" | (cd "$D"; python3 -I mcp/filter-control.py)
