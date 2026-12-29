"""Loopback fixture for DesktopComponentTests. Only synthetic prompts are accepted."""
import json
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

folder = Path(sys.argv[1])
question = "Please describe the lantern."
sentence = "Maya moved the blue lantern beside the window."


def answer(text):
    if text == question:
        return "follow-up-free", {"answer": "这是模拟回复。", "key": None}
    if (text.startswith("Follow-up question:\n" + question + "\n")
            and "\nSource text:\n" + sentence + "\n\nCurrent result title:" in text):
        return "follow-up-anchored", {"answer": "例句中有一盏灯。", "key": None}
    if text == "lantern":
        result = "测试释义：灯笼。"
        return "dictionary", {
            "title": "查词", "summary": result,
            "rows": [{"label": "释义", "value": result}, {"label": "词性", "value": "名词"}],
            "defaultCollectionItem": {"title": text, "note": result, "type": "英文"}
        }
    if text == sentence:
        result = "测试译文：玛雅把蓝灯移到窗边。"
        return "translation", {
            "title": "翻译", "summary": result,
            "rows": [{"label": label, "value": result} for label in ("通用", "书面", "意译")],
            "defaultCollectionItem": {"title": "blue lantern", "note": "蓝灯", "type": "短语"}
        }
    raise ValueError("Unexpected prompt")


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def respond(self, code, label, payload):
        print(code, label, flush=True)
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if self.path != "/v1/chat/completions" or self.headers.get("Authorization") != "Bearer fixture-only":
            return self.respond(403, "unexpected route or credential", {})
        try:
            size = int(self.headers["Content-Length"])
            if not 0 < size <= 65536:
                raise ValueError()
            messages = json.loads(self.rfile.read(size))["messages"]
            label, content = answer(messages[-1]["content"].strip())
        except (ValueError, IndexError, KeyError, TypeError, AttributeError):
            return self.respond(422, "unexpected request", {})
        fail = folder / "fail-next"
        if fail.exists():
            fail.unlink()
            return self.respond(503, "temporary failure", {"error": "unavailable"})
        hold = folder / "hold-next"
        if hold.exists() and hold.read_text().strip() == label:
            hold.unlink()
            print("held", label, flush=True)
            release = folder / "release-held"
            deadline = time.monotonic() + 15
            while not release.exists():
                if time.monotonic() >= deadline:
                    return self.respond(504, "timeout", {})
                time.sleep(0.02)
            release.unlink()
        try:
            self.respond(200, label, {"choices": [{"message": {"role": "assistant", "content": json.dumps(content)}}]})
        except (BrokenPipeError, ConnectionResetError):
            # Some cases deliberately close the panel while a request is pending.
            pass


with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
    (folder / "port").write_text(str(server.server_port))
    server.serve_forever()
