#!/bin/zsh
D=${0:A:h:h}
mkdir -p "$D/out/grokcwd"
P='在「文本编辑」打开的文档末尾补两行：「- Record the demo」和「- Review the README」，然后全选并加粗。'
print "grok › $P"
cd "$D/out/grokcwd"
grok -p "$P" -m grok-4.7 --no-memory --no-subagents --no-plan --disable-web-search --max-turns 12 --tools "use_tool,search_tool" --rules 'Use only transnap__snapshot and transnap__act via use_tool. Start with snapshot(app: "文本编辑", role: "AXTextArea"). Use that ref for act(action: "type_text") and app "文本编辑" for act(action: "press_key"). Press cmd+down before appending the two lines. Then select all and bold. Never request screenshots, save or close. If refused, stop. Finish with one short Chinese sentence.' --deny "Bash" --deny "Edit" --deny "Write" --deny "MCPTool(transnap__app)" --deny "MCPTool(transnap__capture)" --deny "MCPTool(transnap__drag)" --output-format streaming-json </dev/null 2>"$D/out/g.err" | (cd "$D"; python3 -I mcp/filter-control.py)
