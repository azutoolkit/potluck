"""Answers chats with a hub's released models, over the API that OpenAI made common. For one computer next to the hub, and
for trying things out; many computers together are the mesh's work. It listens on this computer only."""

from __future__ import annotations

import json
import secrets
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import torch
from transformers import StoppingCriteria, TextIteratorStreamer

from .engine import Engine
from .hub import Hub, HubError, Say
from .public import load
from .store import Blobs

LARGEST_BODY = 1_000_000


class _Stop(StoppingCriteria):
    def __init__(self):
        self.now = False

    def __call__(self, input_ids, scores, **kwargs):
        return torch.full((input_ids.shape[0],), self.now, device=input_ids.device)


class Models:
    """The released models of a hub, each loaded when it is first asked for. Only names on the hub's list are served, so a model
    that was taken out is gone here as well."""

    def __init__(self, hub: Hub, blobs: Blobs, say: Say):
        self.hub, self.blobs, self.say = hub, blobs, say
        self.place = tempfile.TemporaryDirectory(prefix="potluck-serve-")
        self.loaded: dict[str, Engine] = {}
        self.lock = threading.Lock()
        self.names_at, self.known = 0.0, []

    def names(self) -> list[str]:
        if time.monotonic() - self.names_at > 10:
            self.known = self.hub.call("GET", "/models.json")["models"]
            self.names_at = time.monotonic()
        return self.known

    def engine(self, name: str) -> Engine | None:
        names = self.names()
        name = names[0] if name == "auto" and names else name
        if name not in names:
            return None
        if name not in self.loaded:
            self.say(f"Loading {name}")
            self.loaded[name] = load(self.hub, name, self.blobs, Path(self.place.name))[0]
            self.loaded[name].model.eval()
        return self.loaded[name]


def prompt(engine: Engine, messages: list[dict]) -> str:
    tokenizer = engine.tokenizer
    if tokenizer.chat_template:
        return tokenizer.apply_chat_template(messages, tokenize=False, add_generation_prompt=True)
    names = {"user": "user", "assistant": "bot"}  # models without a format of their own learn this one
    return " ".join(f"{names[one['role']]}: {one['content']}" for one in messages if one["role"] in names) + " bot:"


def write(engine: Engine, messages: list[dict], most: int, stop: _Stop):
    """Gives the answer piece by piece."""
    room = engine.model.config.max_position_embeddings
    ids = engine.tokenizer(prompt(engine, messages), return_tensors="pt")["input_ids"][:, -(room * 3 // 4) :].to(engine.on)
    streamer = TextIteratorStreamer(engine.tokenizer, skip_prompt=True, skip_special_tokens=True, clean_up_tokenization_spaces=False)
    settings = dict(max_new_tokens=min(most, room - ids.shape[1]), do_sample=False, streamer=streamer, stopping_criteria=[stop])
    mask = torch.ones_like(ids)
    thread = threading.Thread(target=engine.model.generate, kwargs=dict(input_ids=ids, attention_mask=mask, **settings), daemon=True)
    thread.start()
    try:
        yield from (piece for piece in streamer if piece)
    finally:
        stop.now = True
        thread.join()


class Handler(BaseHTTPRequestHandler):
    models: Models
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        """Nothing: what people write does not belong in a log."""

    def _json(self, status: int, value) -> None:
        data = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _local(self) -> bool:
        # A page in this computer's browser must not be able to use the model by a name that leads here.
        host = (self.headers.get("Host") or "").rsplit(":", 1)[0]
        if host in ("localhost", "127.0.0.1") and not self.headers.get("Origin"):
            return True
        self._json(403, {"error": {"message": "only programs on this computer"}})
        return False

    def do_GET(self):
        if self._local():
            if self.path == "/v1/models":
                self._json(200, {"object": "list", "data": [{"id": name, "object": "model"} for name in self.models.names()]})
            else:
                self._json(404, {"error": {"message": "not found"}})

    def do_POST(self):
        if not self._local():
            return
        size = int(self.headers.get("Content-Length") or 0)
        if self.path != "/v1/chat/completions" or not 0 < size <= LARGEST_BODY:
            self.close_connection = True
            return self._json(404, {"error": {"message": "not found"}})
        try:
            asked = json.loads(self.rfile.read(size))
            messages, name = asked["messages"], asked["model"]
            most = max(1, min(int(asked.get("max_completion_tokens") or asked.get("max_tokens") or 512), 4096))
            if not all(isinstance(one["content"], str) and isinstance(one["role"], str) for one in messages):
                raise ValueError("content must be text")
        except (ValueError, KeyError, TypeError):
            return self._json(400, {"error": {"message": "the request cannot be read"}})
        with self.models.lock:  # one answer at a time
            try:
                engine = self.models.engine(name)
            except (HubError, OSError):
                return self._json(503, {"error": {"message": "the hub cannot be reached"}})
            if not engine:
                return self._json(404, {"error": {"message": "no such model"}})
            pieces = write(engine, messages, most, _Stop())
            head = {"id": f"chat-{secrets.token_hex(8)}", "created": int(time.time()), "model": name}
            if asked.get("stream"):
                self._stream(head, pieces)
            else:
                message = {"role": "assistant", "content": "".join(pieces)}
                choice = {"index": 0, "message": message, "finish_reason": "stop"}
                self._json(200, {**head, "object": "chat.completion", "choices": [choice]})

    def _stream(self, head: dict, pieces) -> None:
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True

        def tell(delta: dict, reason: str | None = None) -> None:
            choice = {"index": 0, "delta": delta, "finish_reason": reason}
            self.wfile.write(f"data: {json.dumps({**head, 'object': 'chat.completion.chunk', 'choices': [choice]})}\n\n".encode())
            self.wfile.flush()

        try:
            tell({"role": "assistant", "content": ""})
            for piece in pieces:
                tell({"content": piece})
            tell({}, "stop")
            self.wfile.write(b"data: [DONE]\n\n")
        except (BrokenPipeError, ConnectionResetError):
            pass  # nobody reads any more
        finally:
            pieces.close()


def serve(hub: Hub, blobs: Blobs, port: int, say: Say) -> ThreadingHTTPServer:
    handler = type("HubHandler", (Handler,), {"models": Models(hub, blobs, say)})
    return ThreadingHTTPServer(("127.0.0.1", port), handler)
