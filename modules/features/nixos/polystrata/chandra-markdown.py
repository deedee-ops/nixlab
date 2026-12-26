"""Markdown answers from Chandra OCR: chandra-markdown <port> <backend port> <llama-server command...>

Chandra always answers in HTML, whatever the prompt. This starts llama-server on the backend port, passes requests
through to it and converts the answers of (chat) completions. It also stops an answer that got stuck repeating
itself and tries again a little less deterministically, as Chandra's own client does.

The conversion and detect_repeat_token are based on https://github.com/datalab-to/chandra (Apache-2.0), changed for
scanned documents: page headers and footers, image descriptions and checkboxes are kept, tables are Markdown, and
nothing is escaped (searching for a_b has to find a_b).
"""

import contextlib
import http.client
import json
import re
import select
import signal
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from bs4 import BeautifulSoup
from markdownify import MarkdownConverter

RETRIES = 2
SUPERSCRIPT = str.maketrans("0123456789+-=()n", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿ")
SUBSCRIPT = str.maketrans("0123456789+-=()", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎")


class Converter(MarkdownConverter):
    class Options:
        heading_style = "ATX"
        bullets = "-"

    def escape(self, text, parent_tags=None):
        return text

    def convert_div(self, el, text, parent_tags):
        return f"\n\n{text.strip()}\n\n" if text.strip() else ""

    def convert_math(self, el, text, parent_tags):
        if el.get("display") == "block":
            return f"\n\n$${text.strip()}$$\n\n"
        return f"${text.strip()}$"

    def convert_sup(self, el, text, parent_tags):
        up = text.translate(SUPERSCRIPT)
        return up if not set(up) & set(text) else f"^{text}"

    def convert_sub(self, el, text, parent_tags):
        down = text.translate(SUBSCRIPT)
        return down if not set(down) & set(text) else f"_{text}"

    def convert_li(self, el, text, parent_tags):
        # the number is often in the text as well
        if el.parent is not None and el.parent.name == "ol":
            text = re.sub(r"^\s*\d+[.)]\s+", "", text, count=1)
        return super().convert_li(el, text, parent_tags)


def span(cell, name):
    value = str(cell.get(name, "1"))
    return min(max(int(value), 1), 100) if value.isdigit() else 1


def flatten_table(soup, table):
    """Empty cells in place of rowspan and colspan, which Markdown doesn't have; otherwise the columns shift."""
    pending = {}
    for row in table.find_all("tr"):
        if row.find_parent("table") is not table:
            continue
        cells, column = [], 0

        def fill():
            nonlocal column
            while pending.get(column, 0) > 0:
                pending[column] -= 1
                cells.append(soup.new_tag("td"))
                column += 1

        for cell in row.find_all(["td", "th"], recursive=False):
            fill()
            rows, columns = span(cell, "rowspan"), span(cell, "colspan")
            for name in ("rowspan", "colspan"):
                cell.attrs.pop(name, None)
            for i in range(columns):
                cells.append(cell if i == 0 else soup.new_tag(cell.name))
                pending[column] = rows - 1
                column += 1
        fill()
        for cell in cells:
            row.append(cell)
    for cell in table.find_all(["td", "th"]):
        for br in cell.find_all("br"):
            br.replace_with(" ")
        for text in cell.find_all(string=True):
            if "|" in text:
                text.replace_with(text.replace("|", "\\|"))


def to_markdown(html):
    html = re.sub(r"^\s*```(?:html)?\s*\n(.*?)\n?```\s*$", r"\1", html, flags=re.S)
    if not re.search(r"</?[a-zA-Z][^<>]*>", html):
        return html.strip()
    soup = BeautifulSoup(html, "html.parser")
    for block in soup.find_all(attrs={"data-label": "Blank-Page"}):
        block.decompose()
    for tag in soup.find_all(["script", "style"]):
        tag.decompose()
    for box in soup.find_all("input"):
        if box.get("type") in ("checkbox", "radio"):
            box.replace_with("[x] " if box.has_attr("checked") else "[ ] ")
        else:
            box.replace_with(box.get("value") or "____")
    for img in soup.find_all("img"):
        alt = (img.get("alt") or "").strip()
        # the block around it usually repeats the description
        around = img.parent.get_text(" ", strip=True) if img.parent else ""
        img.replace_with(f"[{alt}] " if alt and alt not in around else "")
    for table in soup.find_all("table"):
        flatten_table(soup, table)
    text = Converter().convert_soup(soup)
    text = "\n".join(line.rstrip() for line in text.split("\n"))
    text = re.sub(r"(\[[x ]\]) +", r"\1 ", text)
    return re.sub(r"\n{3,}", "\n\n", text).strip()


def detect_repeat_token(text, base_max_repeats=4, window_size=500, scaling_factor=3.0):
    for length in range(1, min(window_size // 2, len(text)) + 1):
        candidate = text[-length:]
        max_repeats = int(base_max_repeats * (1 + scaling_factor / length))
        count, pos = 0, len(text) - length
        while pos >= 0 and text[pos:pos + length] == candidate:
            count += 1
            pos -= length
        if count > max_repeats:
            return True
    return False


class ClientGone(Exception):
    pass


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    backend_port = 0

    def log_message(self, *args):
        pass

    def client_gone(self):
        readable, _, _ = select.select([self.connection], [], [], 0)
        return bool(readable) and self.connection.recv(1, socket.MSG_PEEK) == b""

    def reply(self, status, body, content_type="application/json"):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def backend(self, method, path, body=None):
        connection = http.client.HTTPConnection("127.0.0.1", self.backend_port, timeout=900)
        headers = {"Content-Type": self.headers.get("Content-Type", "application/json")}
        connection.request(method, path, body, headers)
        return connection, connection.getresponse()

    def pass_through(self, method, body=None):
        try:
            connection, response = self.backend(method, self.path, body)
        except OSError:
            self.reply(503, b'{"error":{"message":"llama-server is not up","code":503}}')
            return
        self.reply(response.status, response.read(), response.getheader("Content-Type", "application/json"))
        connection.close()

    def generate(self, path, request, chat):
        """One answer: (text, last chunk, finish reason, stuck). Streamed, so it can be cut short."""
        body = json.dumps({**request, "stream": True, "stream_options": {"include_usage": True}})
        connection, response = self.backend("POST", path, body)
        try:
            if response.status != 200:
                return response.status, response.read()
            text, thoughts, last, finish, checked = "", "", {}, None, 0
            for line in response:
                if not line.startswith(b"data: ") or line.startswith(b"data: [DONE]"):
                    continue
                chunk = json.loads(line[6:])
                if "error" in chunk:
                    return 500, json.dumps(chunk).encode()
                last = {**last, **chunk}
                for choice in chunk.get("choices", []):
                    text += (choice["delta"].get("content") if chat else choice.get("text")) or ""
                    thoughts += (choice["delta"].get("reasoning_content") if chat else "") or ""
                    finish = choice.get("finish_reason") or finish
                if self.client_gone():
                    raise ClientGone
                if len(text) - checked > 1000:
                    checked = len(text)
                    # a long run only: dotted lines and empty table rows repeat legitimately
                    if detect_repeat_token(text, base_max_repeats=60):
                        return text, last, "length", True
            # Chandra sometimes writes the page inside its thinking block
            text = text if text.strip() else thoughts
            # an answer that ended by itself wasn't stuck
            return text, last, finish, finish == "length" and detect_repeat_token(text)
        finally:
            # llama-server stops generating when the connection goes away
            connection.close()

    def do_GET(self):
        self.pass_through("GET")

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        path = self.path.split("?")[0]
        if not path.endswith("/completions"):
            self.pass_through("POST", body)
            return
        try:
            request = json.loads(body)
            if not isinstance(request, dict):
                raise ValueError
        except ValueError:
            self.reply(400, b'{"error":{"message":"invalid JSON","code":400}}')
            return
        chat = path.endswith("/chat/completions")
        started = time.time()
        try:
            for attempt in range(RETRIES + 1):
                if attempt:
                    request.update(temperature=0.2 * (attempt + 1), top_p=0.95)
                result = self.generate(self.path, request, chat)
                if isinstance(result[0], int):
                    self.reply(*result)
                    return
                text, last, finish, stuck = result
                if not stuck:
                    break
                print(f"chandra-markdown: the answer repeats itself (attempt {attempt + 1})", flush=True)
            markdown = to_markdown(text)
            print(f"chandra-markdown: {len(text)} characters of HTML -> {len(markdown)} of Markdown "
                  f"in {time.time() - started:.1f} s", flush=True)
            self.answer(request, chat, markdown, last, finish or "stop")
        except ClientGone:
            print("chandra-markdown: the client left, answer dropped", flush=True)
            self.close_connection = True
        except (OSError, http.client.HTTPException) as error:
            print(f"chandra-markdown: {error}", flush=True)
            self.close_connection = True
            with contextlib.suppress(OSError):  # the client may be what went away
                self.reply(502, json.dumps({"error": {"message": str(error), "code": 502}}).encode())

    def answer(self, request, chat, markdown, last, finish):
        base = {k: v for k, v in last.items() if k not in ("choices", "object")}
        kind = "chat.completion" if chat else "text_completion"
        choice = {"index": 0, "finish_reason": finish}
        if not request.get("stream"):
            choice.update({"message": {"role": "assistant", "content": markdown}} if chat else {"text": markdown})
            self.reply(200, json.dumps({**base, "object": kind, "choices": [choice]}).encode())
            return
        # the conversion needs the whole page, so a streaming client gets it in one chunk
        choice.update({"delta": {"role": "assistant", "content": markdown}} if chat else {"text": markdown})
        chunk = {**base, "object": kind + ".chunk" if chat else kind, "choices": [choice]}
        self.reply(200, f"data: {json.dumps(chunk)}\n\ndata: [DONE]\n\n".encode(), "text/event-stream")


def main():
    port, backend_port, command = int(sys.argv[1]), int(sys.argv[2]), sys.argv[3:]
    Handler.backend_port = backend_port
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    server.daemon_threads = True
    backend = subprocess.Popen(command)
    # llama-swap signals the whole process group; passing it on would be a second one, which makes llama-server abort
    for sig in (signal.SIGTERM, signal.SIGINT):
        signal.signal(sig, lambda *_: None)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    sys.exit(max(backend.wait(), 0))


if __name__ == "__main__":
    main()
