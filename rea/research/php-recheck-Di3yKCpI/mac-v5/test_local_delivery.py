"""Exercise the PHP response reader, JSON handling and media path with loopback-only HTTP."""
import hashlib
import http.client
import json
import os
import re
import shutil
import socket
import subprocess
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

LAB = Path(__file__).resolve().parent
ROOT = LAB.parents[2]
SAMPLE = ROOT / "HongguoDesktop/docs/evidence/downloads/坠崖捡个参娃娃_7689863296106646590/第002集_1080p.mp4"
APP = ROOT / "HongguoPHP"

def check(condition, detail):
    if not condition:
        raise RuntimeError(detail)

class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        if self.path != "/model":
            return self.send_error(404)
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        self.server.model_calls += 1
        code, body = self.server.fixture
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path != "/saved.mp4":
            return self.send_error(404)
        data = self.server.sample
        pair = re.fullmatch(r"bytes=(\d+)-(\d+)", self.headers.get("Range", ""))
        if not pair:
            return self.send_error(416)
        first, last = map(int, pair.groups())
        if not 0 <= first <= last < len(data):
            return self.send_error(416)
        self.server.media_calls += 1
        self.send_response(206)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Content-Length", str(last - first + 1))
        self.send_header("Content-Range", f"bytes {first}-{last}/{len(data)}")
        self.end_headers()
        self.wfile.write(data[first:last+1])

def make_copy(tmp, address):
    # Keep only the app's ID validation and response/transport routines in common.php.
    # Do not copy device data, sign requests or contact any remote server.
    root = tmp / "web"
    root.mkdir()
    for name in ("api.php", "video.php", "play.php"):
        shutil.copyfile(APP/name, root/name)
    src = (APP/"common.php").read_text()
    id_function = src[src.index("function hg_vid("):src.index("function hg_profile(")]
    method = src[src.index("function hg_app_request("):].split("{", 1)[0]
    reader = src[src.index("$handle=curl_init($url);$raw=''"):]
    check(reader.count("CURLPROTO_HTTPS")==1, "Unexpected protocol selector")
    reader = reader.replace("CURLPROTO_HTTPS", "CURLPROTO_HTTP")
    preamble = """
        if ($method !== 'POST') throw new RuntimeException('Unexpected fixture method');
        $url = 'http://127.0.0.1:PORT/model';
        $list = ['Content-Type: application/json'];
        $body = '{}';
    """.replace("PORT", str(address))
    (root/"common.php").write_text("<?php\ndeclare(strict_types=1);\n" + id_function + method + "{" + preamble + reader)
    subprocess.run(["php", "-l", str(root/"common.php")], check=True, stdout=subprocess.DEVNULL)
    return root

def call(port, action, span=None, method="GET"):
    client = http.client.HTTPConnection("127.0.0.1", port, timeout=15)
    try:
        path = "/api.php?action=" + action + "&vid=1234567890123456789"
        client.request(method, path, headers={"Range": span} if span else {})
        response = client.getresponse()
        return response.status, response.headers, response.read()
    finally:
        client.close()

def exercise(port, server, tmp):
    failures = [
        ("zero_bytes", 200, b"", "平台返回空响应"),
        ("whitespace", 200, b" \r\n", "平台返回空响应"),
        ("invalid_json", 200, b'{', "JSON"),
        ("http_401", 401, b"", "HTTP 401"),
        ("http_403", 403, b"", "HTTP 403"),
        ("http_429", 429, b"", "HTTP 429"),
        ("business_error", 200, b'{"code":110,"message":"test"}', "业务错误 110"),
        ("no_model", 200, b'{"code":0,"data":{}}', "视频模型为空"),
        ("no_tracks", 200, b'{"code":0,"data":{"video_model":{"video_list":[]}}}', "视频列表"),
    ]
    summary = {}
    for name, upstream, raw, error in failures:
        server.fixture = upstream, raw
        before = server.model_calls
        for action in ("video","play","download"):
            status, headers, body = call(port, action)
            check(status==502 and headers.get_content_type()=="application/json", (name,action,status))
            check("Content-Disposition" not in headers and error in json.loads(body)["error"], (name,action,body[:150]))
            check(server.media_calls==0, "Unexpected media request")
        check(server.model_calls==before+3, "Unexpected HTTP retries")
        summary[name] = {"source_http":upstream, "source_body_bytes":len(raw), "actions_checked":3, "local_http":502}
    print("PASS error handling, 27 requests without media traffic", flush=True)
    data = server.sample
    size = len(data)
    address = f"http://127.0.0.1:{server.server_port}/saved.mp4"
    model = {"video_list":{"sample":{"main_url":address, "video_meta":{"size":size, "definition":"1080p"}}}}
    server.fixture = 200, json.dumps({"code":0,"data":{"video_model":json.dumps(model)}}).encode()
    status, _, body = call(port, "video")
    check(status==200 and json.loads(body)["data"]["video_model"] == model, "Model could not be read")
    status, headers, body = call(port, "play", method="HEAD")
    check(status==200 and not body and int(headers["Content-Length"])==size and server.media_calls==0, "HEAD failed")
    pieces = []
    for start, end in [(0,1023), (262121,262499), (size//2, size//2+2047), (size-512, size-1)]:
        status, headers, body = call(port, "play", f"bytes={start}-{end}")
        check(status==206 and body==data[start:end+1] and headers["Content-Range"]==f"bytes {start}-{end}/{size}", (start,end,status))
        pieces.append([start,end])
    before = server.media_calls
    status, headers, body = call(port, "download")
    check(status==200 and headers.get_content_type()=="video/mp4" and headers["Content-Disposition"].startswith("attachment"), "Not an attachment")
    check(int(headers["Content-Length"])==size and body==data, "Incomplete or changed file")
    local = tmp / "local-replay.mp4"
    local.write_bytes(body)
    subprocess.run(["ffmpeg","-nostdin","-v","error","-xerror","-i",str(local),"-map","0:v","-map","0:a","-f","null","-"],check=True)
    av = json.loads(subprocess.check_output(["swift",str(LAB.parent/"verify_local_mp4.swift"),str(local)],text=True))
    check(av["both_readers_completed"] and av["isPlayable"] and av["decoded_video_frames"]>0, "AVFoundation failed")
    check(max(abs(av[k]-av["duration_seconds"]) for k in ("audio_end","video_end"))<0.1, "Abbreviated track")
    print("PASS 4 seeks, full historical MP4 download, FFmpeg and AVFoundation",flush=True)
    return {"scope":"Loopback test only. Synthetic model and historical clear MP4. No live platform request, signature, decryption or new episode.",
            "source":str(SAMPLE.relative_to(ROOT)), "errors":summary, "model_calls":server.model_calls,
            "media_calls_on_errors":0, "verified_ranges":pieces, "download_blocks":server.media_calls-before,
            "download_bytes":size,"download_matches_source":True,"sha256":hashlib.sha256(body).hexdigest(),"ffmpeg":"passed","AVFoundation":av}

def main():
    with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer(("127.0.0.1",0), Fixture) as server:
        tmp = Path(tmp)
        server.model_calls = server.media_calls = 0
        server.sample = SAMPLE.read_bytes()
        root = make_copy(tmp, server.server_port)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        with socket.socket() as s:
            s.bind(("127.0.0.1",0))
            port = s.getsockname()[1]
        env = {**os.environ, "NO_PROXY":"127.0.0.1", "no_proxy":"127.0.0.1"}
        with (tmp/"php.log").open("wb") as log:
            proc = subprocess.Popen(["php","-S",f"127.0.0.1:{port}","-t",str(root)],stderr=log,env=env)
            try:
                for _ in range(100):
                    check(proc.poll() is None,"PHP startup failed")
                    try:
                        with socket.create_connection(("127.0.0.1",port),timeout=0.1):
                            break
                    except OSError:
                        time.sleep(0.02)
                else:
                    raise TimeoutError("PHP server did not become ready")
                result = exercise(port, server, tmp)
                (LAB/"local-delivery.json").write_text(json.dumps(result, ensure_ascii=False, indent=2)+"\n")
            finally:
                proc.terminate()
                proc.wait(timeout=5)
                server.shutdown()

if __name__ == "__main__":
    main()
