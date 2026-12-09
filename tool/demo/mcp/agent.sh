#!/bin/zsh
exec "${0:A:h}/run-pi.sh" g \
  '在「文本编辑」打开的文档末尾补两行：「- Record the demo」和「- Review the README」，然后全选并加粗。' \
  'Use only mcp__transnap__snapshot and mcp__transnap__act. Start with mcp__transnap__snapshot(app: "文本编辑", role: "AXTextArea"). Use that ref for mcp__transnap__act(action: "type_text") and app "文本编辑" for mcp__transnap__act(action: "press_key"). Press cmd+down before appending the two lines. Then select all and bold. Never request screenshots, save or close. If refused, stop. Finish with one short Chinese sentence.'
