import json
import re
import sys


def filter_events(tools, describe, log_path, log_success, text_limit):
    tool_names = {f"mcp__transnap__{name}": name for name in tools}
    final_text = ""
    pending = set()
    has_result = False
    tool_failed = False
    for line in sys.stdin:
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if not isinstance(event, dict):
            continue

        event_type = event.get("type")
        name = tool_names.get(event.get("toolName"))
        if event_type == "tool_execution_start" and name:
            pending.add(event["toolCallId"])
            print("▸ " + describe(name, event.get("args") or {}), flush=True)
        elif event_type == "tool_execution_end" and name:
            pending.discard(event["toolCallId"])
            has_result = True
            failed = event["isError"]
            tool_failed |= failed
            if failed or log_success:
                with open(log_path, "a", encoding="utf-8") as log:
                    log.write(json.dumps(event, ensure_ascii=False)[:1500] + "\n")
                print("  ✗" if failed else "  ✓", flush=True)
        elif event_type == "message_end" and event["message"]["role"] == "assistant":
            message = event["message"]
            final_text = ""
            if message["stopReason"] == "stop":
                final_text = "".join(
                    block["text"] for block in message["content"] if block["type"] == "text"
                ).strip()

    if not final_text:
        print("✗ Pi 未返回结语。", flush=True)
        return 1
    incomplete = not has_result or bool(pending)
    if incomplete:
        print("✗ Pi 未完成工具调用。", flush=True)
    sentences = re.findall(r".+?(?:[。！？]+[」』”’）]*|[.!?]+(?=\s|$)|$)", final_text, re.MULTILINE)
    print(sentences[-1].strip()[:text_limit], flush=True)
    return int(tool_failed or incomplete)
