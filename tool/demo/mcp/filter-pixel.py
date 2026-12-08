import json
import sys

text = ""
for line in sys.stdin:
    try:
        event = json.loads(line)
    except ValueError:
        continue
    if not isinstance(event, dict):
        continue
    if event.get("type") == "tool_call":
        text = ""
        raw = event.get("rawInput")
        if not isinstance(raw, dict) or not isinstance(raw.get("tool_name"), str):
            continue
        name = raw["tool_name"].removeprefix("transnap__")
        args = raw.get("tool_input")
        args = args if isinstance(args, dict) else {}
        if name == "drag" and isinstance(args.get("path"), str):
            label = "drag  " + args["path"][:74]
        elif name == "drag" and all(key in args for key in ("x", "y", "to_x", "to_y")):
            label = f"drag  ({args['x']},{args['y']}) → ({args['to_x']},{args['to_y']})"
        elif name == "act" and args.get("action") == "click" and "x" in args and "y" in args:
            label = f"click ({args['x']},{args['y']})"
        elif name == "act":
            label = str(args.get("action") or name)
        else:
            label = name
        if label:
            print("▸ " + label, flush=True)
    elif event.get("type") == "tool_call_update" and event.get("status") == "failed":
        with open("out/h.log", "a", encoding="utf-8") as log:
            log.write(json.dumps(event, ensure_ascii=False)[:1500] + "\n")
        print("  ✗", flush=True)
    elif event.get("type") == "text" and isinstance(event.get("data"), str):
        text += event["data"]
print("✓ " + text.strip()[:60], flush=True)
