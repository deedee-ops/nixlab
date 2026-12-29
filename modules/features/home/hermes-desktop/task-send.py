"""Send stdin to an existing chat of a Hermes agent through the gateway's WebSocket (the one Hermes Desktop uses) and
print the agent's reply. Exit codes: 1 = failed, 3 = the chat waits for its owner, 124 = no reply in time."""

import json
import os
import sys
import time
import uuid
from urllib.parse import quote

from websockets.exceptions import InvalidStatus, WebSocketException
from websockets.sync.client import connect

TIMEOUT = 300


class Failed(Exception):
    def __init__(self, message, code=1):
        super().__init__(message)
        self.code = code


def receive(ws, deadline):
    return json.loads(ws.recv(timeout=max(0, deadline - time.monotonic())))


def call(ws, deadline, events, method, **params):
    """One JSON-RPC request; events that arrive before its answer are kept."""
    request = uuid.uuid4().hex
    ws.send(json.dumps({"jsonrpc": "2.0", "id": request, "method": method, "params": params}))
    while True:
        frame = receive(ws, deadline)
        if frame.get("id") == request:
            if "error" in frame:
                raise Failed(f"{method} {params.get('title', '')}: {frame['error'].get('message')}")
            return frame["result"]
        events.append(frame)


def send(text):
    # the socket serves every agent of the machine, `profile` picks one; without it the default agent answers
    target = {"profile": os.environ["HERMES_AGENT"]}
    with open(os.environ["HERMES_TOKEN_FILE"]) as file:
        token = file.read().strip()
    deadline = time.monotonic() + TIMEOUT
    events = []
    with connect(f"{os.environ['HERMES_URL']}/api/ws?token={quote(token, safe='')}", max_size=None) as ws:
        # by title, so a new chat of that name takes over
        chat = call(ws, deadline, events, "session.resume", title=os.environ["HERMES_CHAT"], **target)
        target["session_id"] = chat["session_id"]
        # finite: nobody is here to answer questions
        receipt = call(ws, deadline, events, "prompt.submit", input_id=uuid.uuid4().hex, text=text, finite=True, **target)
        while True:
            try:
                event = (events.pop(0) if events else receive(ws, deadline)).get("params", {})
            except WebSocketException as error:
                raise Failed("Connection lost after sending. The task may still get filed, check the chat first.") from error
            if event.get("session_id") != target["session_id"]:
                continue
            if event.get("type") in ("approval.request", "clarify.request"):
                raise Failed("the agent asks something", 3)
            payload = event.get("payload") or {}
            admission = event.get("admission_id") or payload.get("admission_id")
            if event.get("type") != "message.complete" or admission != receipt["admission_id"]:
                continue
            reply = payload.get("text") or ""
            if payload.get("outcome") != "completed":
                raise Failed(reply or f"the turn ended as {payload.get('outcome')}")
            return reply


try:
    print(send(sys.stdin.read()))
except Failed as error:
    print(error, file=sys.stderr)
    sys.exit(error.code)
except TimeoutError:
    sys.exit(124)
except InvalidStatus as error:
    # its text has no URL, so no token
    print(f"The gateway refused the connection: HTTP {error.response.status_code}", file=sys.stderr)
    sys.exit(1)
except (OSError, WebSocketException) as error:
    print(f"Hermes gateway: {error}", file=sys.stderr)
    sys.exit(1)
