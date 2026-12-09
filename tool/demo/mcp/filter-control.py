import json

from filter_events import filter_events


def describe_control(name, args):
    return f"transnap.{name} " + json.dumps(args, ensure_ascii=False)[:74]


raise SystemExit(filter_events(
    {"snapshot", "act"}, describe_control, "out/g.log", log_success=True, text_limit=200
))
