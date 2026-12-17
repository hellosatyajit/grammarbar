"""Local, deterministic transport fixture; never a model-quality benchmark."""
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import sys


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        text = body["messages"][-1]["content"].split("\n\n", 1)[1]
        if text == "I cannot fail .":
            self.send_response(503)
            self.end_headers()
            self.wfile.write(b'{"error":{"message":"Intentional failure fallback fixture"}}')
            return
        result = text.replace("She have ", "She has ").replace(" .", ".")
        response = {"message": {"role": "assistant", "content": result}, "done_reason": "stop", "prompt_eval_count": 20, "eval_count": 6}
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps(response).encode())

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    server = HTTPServer(("127.0.0.1", 0), Handler)
    with open(sys.argv[1], "w") as file:
        file.write(str(server.server_port))
    server.serve_forever()
