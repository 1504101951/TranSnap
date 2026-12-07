import sys, json
text = ""; shown = False
for line in sys.stdin:
    try: d = json.loads(line)
    except ValueError: continue
    if d.get("type") == "tool_call":
        raw = d.get("rawInput") or {}; shown = bool(raw.get("tool_name"))
        if raw.get("tool_name"):
            args = {k: v for k, v in (raw.get("tool_input") or {}).items()}
            print("▸ " + raw["tool_name"].replace("__", ".") + " " + json.dumps(args, ensure_ascii=False)[:74], flush=True)
        text = ""
    elif d.get("type") == "tool_call_update" and d.get("status") in ("failed", "completed"):
        body = json.dumps(d.get("content"), ensure_ascii=False)
        open("out/g.log", "a").write(body[:1500] + "\n")
        if shown: print("  ✓" if d["status"] == "completed" else "  ✗", flush=True)
    elif d.get("type") == "text": text += d.get("data", "")
print("\n" + text.strip()[:200], flush=True)
