from filter_events import filter_events


def describe_pixel(name, args):
    if name == "app":
        return f"app {args.get('action', '')}".rstrip()
    target = f" window_id={args['window_id']}" if "window_id" in args else ""
    if name == "drag" and isinstance(args.get("path"), str):
        path = " ".join(args["path"].split())
        if len(path) > 74:
            path = path[:73] + "…"
        return f"drag{target}  {path}"
    if name == "act" and args.get("action") == "click" and "x" in args and "y" in args:
        return f"click{target} ({args['x']},{args['y']})"
    return name + target


raise SystemExit(filter_events(
    {"app", "capture", "act", "drag"}, describe_pixel, "out/h.log", log_success=False, text_limit=60
))
