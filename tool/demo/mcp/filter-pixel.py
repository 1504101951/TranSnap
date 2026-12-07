import sys, json
text = ""; shown = False
for line in sys.stdin:
    try: d = json.loads(line)
    except ValueError: continue
    if d.get("type") == "tool_call":
        raw = d.get("rawInput") or {}; name = (raw.get("tool_name") or "").replace("transnap__", ""); a = raw.get("tool_input") or {}
        shown = bool(name); text = ""
        if name == "drag": print(f"▸ drag  ({a.get('x')},{a.get('y')}) → ({a.get('to_x')},{a.get('to_y')})", flush=True)
        elif name == "click": print(f"▸ click ({a.get('x')},{a.get('y')})", flush=True)
        elif name: print("▸ " + name, flush=True)
    elif d.get("type") == "tool_call_update" and d.get("status") == "failed":
        open("out/h.log", "a").write(json.dumps(d, ensure_ascii=False)[:1500] + "\n"); print("  ✗", flush=True)
    elif d.get("type") == "text": text += d.get("data", "")
print("✓ " + text.strip()[:60], flush=True)
