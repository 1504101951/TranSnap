import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


def tool_event(phase, tool, **fields):
    return {
        "type": f"tool_execution_{phase}", "toolName": f"mcp__transnap__{tool}",
        "toolCallId": tool, **fields,
    }


def assistant_message(stop_reason, *content):
    return {
        "type": "message_end",
        "message": {"role": "assistant", "stopReason": stop_reason, "content": content},
    }


def run_filter(scene, events):
    name = {"g": "control", "h": "pixel"}[scene]
    script = Path(__file__).with_name(f"filter-{name}.py").resolve()
    thread = os.environ.get("CODEX_THREAD_ID", "test")
    with tempfile.TemporaryDirectory(prefix=f"transnap-pi-filters.{thread}.") as directory:
        output = Path(directory) / "out"
        output.mkdir()
        result = subprocess.run(
            [sys.executable, "-E", "-s", "-B", script],
            cwd=directory,
            input="\n".join(json.dumps(event) for event in events),
            text=True, capture_output=True, check=False,
        )
        log = output / f"{scene}.log"
        log_lines = log.read_text(encoding="utf-8").splitlines() if log.exists() else []
    return result, log_lines


class FilterTests(unittest.TestCase):
    def test_control_displays_allowed_calls_and_only_final_sentence(self):
        success = tool_event("end", "snapshot", isError=False, result={"content": ["文档正文"]})
        edit = tool_event("end", "act", isError=False, result={"content": ["已修改"]})
        result, logs = run_filter("g", [
            {"type": "message_update", "assistantMessageEvent": {"type": "thinking_delta", "delta": "隐藏推理"}},
            assistant_message("toolUse", {"type": "text", "text": "我先检查。"}),
            tool_event("start", "snapshot", args={"app": "文本编辑"}),
            tool_event("start", "capture", args={"display_index": 0}),
            success,
            tool_event("start", "act", args={"action": "type_text", "ref": "editor"}),
            edit,
            assistant_message(
                "stop", {"type": "text", "text": "已读取文档。已修改文档！！"},
                {"type": "thinking", "thinking": "隐藏推理"},
            ),
        ])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [
            '▸ transnap.snapshot {"app": "文本编辑"}',
            "  ✓",
            '▸ transnap.act {"action": "type_text", "ref": "editor"}',
            "  ✓",
            "已修改文档！！",
        ])
        self.assertEqual(list(map(json.loads, logs)), [success, edit])

    def test_pixel_displays_window_targets_and_clips_only_long_paths(self):
        window = {"window_id": 37}
        curve = "M 5 3 Q 4 12 17 18"
        long_path = curve + " T 23 16" * 10
        failure = tool_event("end", "drag", toolCallId="long", isError=True, result={"content": ["拒绝"]})
        result, logs = run_filter("h", [
            tool_event("start", "app", args={"action": "windows"}),
            tool_event("end", "app", isError=False, result={"content": ["37 画板"]}),
            tool_event("start", "capture", args={**window, "output": "image"}),
            tool_event("end", "capture", isError=False, result={"content": [{"type": "image", "data": "image-data"}]}),
            tool_event("start", "act", args={**window, "action": "click", "x": 0, "y": 8}),
            tool_event("end", "act", isError=False, result={"content": ["已点击"]}),
            tool_event("start", "drag", args={**window, "path": curve}),
            tool_event("end", "drag", isError=False, result={"content": ["已拖动"]}),
            tool_event("start", "drag", toolCallId="long", args={**window, "path": long_path}),
            failure,
            assistant_message("stop", {"type": "text", "text": "已停止绘图。"}),
        ])
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [
            "▸ app windows", "▸ capture window_id=37", "▸ click window_id=37 (0,8)",
            "▸ drag window_id=37  " + curve, "▸ drag window_id=37  " + long_path[:73] + "…",
            "  ✗", "已停止绘图。",
        ])
        self.assertEqual(list(map(json.loads, logs)), [failure])

    def test_final_sentence_survives_missing_tool_result(self):
        result, logs = run_filter("g", [
            tool_event("start", "snapshot", args={"app": "文本编辑"}),
            assistant_message("stop", {"type": "text", "text": "没有收到工具结果。"}),
        ])
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stdout.splitlines(), [
            '▸ transnap.snapshot {"app": "文本编辑"}',
            "✗ Pi 未完成工具调用。",
            "没有收到工具结果。",
        ])
        self.assertEqual(logs, [])

    def test_provider_failure_discards_partial_assistant_text(self):
        result, logs = run_filter("h", [
            assistant_message("error", {"type": "text", "text": "未完成的回复"}),
        ])
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertEqual(result.stdout, "✗ Pi 未返回结语。\n")
        self.assertEqual(logs, [])


if __name__ == "__main__":
    unittest.main()
