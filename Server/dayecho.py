"""DayEcho 小型个人 HTTPS 服务。Python 3.9+，只使用标准库。"""

import datetime as dt
import hashlib
import hmac
import json
import os
import re
import socket
import sqlite3
import ssl
import sys
import threading
import time
import uuid
from contextlib import closing
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import engine
from engine import Problem, compact


def state_dir():
    path = Path(os.environ.get("DAYECHO_STATE", Path.home() / "Library/Application Support/DayEcho"))
    path.mkdir(parents=True, mode=0o700, exist_ok=True)
    if path.stat().st_mode & 0o077:
        raise ValueError("请使用仅本人可读写的 DAYECHO_STATE 专用目录（0700）。")
    return path


def sha(data):
    return hashlib.sha256(data).hexdigest()


class CacheMiss(Exception):
    pass


class Ledger:
    """本机单进程串行化付费调用，先登记预算，再提交请求。"""
    def __init__(self, path):
        self.db = path / "ledger.sqlite3"
        self.lock = threading.Lock()
        hours = int(os.environ.get("DAYECHO_CACHE_HOURS", "24"))
        if not 0 <= hours <= 24:
            raise ValueError("DAYECHO_CACHE_HOURS 取 0 至 24 小时。")
        self.ttl = hours * 3600
        self.memory = {}
        with closing(sqlite3.connect(self.db)) as db:
            db.executescript("""
                PRAGMA secure_delete=ON;
                CREATE TABLE IF NOT EXISTS usage (day TEXT, kind TEXT, units INTEGER, PRIMARY KEY(day,kind));
                CREATE TABLE IF NOT EXISTS cache (id TEXT PRIMARY KEY, fingerprint TEXT, created INTEGER, result TEXT);
            """)
            self.db.chmod(0o600)
        self.cleanup()
        # Only pre-existing disk entries can use the older, full-ID grouping.
        with closing(sqlite3.connect(self.db)) as db:
            previous = self.ttl and db.execute("SELECT 1 FROM cache LIMIT 1").fetchone()
        self.compat_until = time.monotonic() + self.ttl if previous else 0

    def cleanup(self):
        with self.lock, closing(sqlite3.connect(self.db)) as db:
            db.execute("PRAGMA secure_delete=ON")
            db.execute("DELETE FROM cache WHERE created <= ?", (time.time() - self.ttl,))
            db.commit()
            self.memory = {k: v for k, v in self.memory.items() if v[2] > time.time() - 86400}

    @staticmethod
    def used(db, day, kind):
        row = db.execute("SELECT units FROM usage WHERE day=? AND kind=?", (day, kind)).fetchone()
        return row[0] if row else 0

    def cached(self, db, key):
        existing = (db.execute("SELECT fingerprint,result,created FROM cache WHERE id=?", (key,)).fetchone()
                    if self.ttl else self.memory.get(key))
        if existing and existing[2] > time.time() - (self.ttl or 86400):
            return existing
        return None

    def budget(self, limit):
        # 健康检查只读取已登记的次数，长任务运行时不等待模型。
        with closing(sqlite3.connect(self.db, timeout=0.15)) as db:
            day = dt.date.today().isoformat()
            return {"day": day, "used": self.used(db, day, "digest"), "limit": limit}

    def check_layer(self, keys, limit):
        with self.lock, closing(sqlite3.connect(self.db)) as db:
            missing = sum(self.cached(db, key) is None for key in set(keys))
            if not missing:
                return  # 全部命中时，下一层可能也已缓存。
            remaining = max(0, limit - self.used(db, dt.date.today().isoformat(), "digest"))
            # 新分组通常还要合并一次。输出长度未知，逐层复核，每次调用仍单独扣减。
            estimate = missing + int(len(keys) > 1)
            if estimate > remaining:
                raise Problem(429, f"接下来预计需调用模型 {estimate} 次，Mac 今日还可调用 {remaining} 次。"
                                   "请在「整理范围」减少记录，或明天再试。")

    def run(self, kind, key, fingerprint, units, limit, produce):
        with self.lock, closing(sqlite3.connect(self.db)) as db:
            today = dt.date.today().isoformat()
            existing = self.cached(db, key)
            if existing:
                if existing[0] != fingerprint:
                    raise Problem(409, "录音编号与先前文件不匹配。")
                return json.loads(existing[1])
            db.execute("BEGIN IMMEDIATE")
            total = self.used(db, today, kind) + units
            if total > limit:
                raise Problem(429, "已达到本机每日预算，明天再试。")
            db.execute("INSERT OR REPLACE INTO usage VALUES (?,?,?)", (today, kind, total))
            db.commit()  # 超时也可能已计费，故失败不退回本地预算。
            result = produce()
            if self.ttl:
                db.execute("INSERT OR REPLACE INTO cache VALUES (?,?,?,?)",
                           (key, fingerprint, int(time.time()), compact(result)))
                db.commit()
            else:
                self.memory[key] = (fingerprint, compact(result), time.time())
            return result


class Service:
    def __init__(self):
        token = os.environ.get("DAYECHO_TOKEN", "")
        if not re.fullmatch(r"[A-Za-z0-9_-]{32,128}", token) or len(set(token)) < 10:
            raise ValueError("请用 secrets.token_urlsafe(32) 生成 DAYECHO_TOKEN。")
        self.auth = ("Bearer " + token).encode()
        self.mode = os.environ.get("DAYECHO_MODE", "mock")
        self.summary = "mock" if self.mode == "mock" else os.environ.get("DAYECHO_SUMMARY")
        self.audio_enabled = self.mode == "live" and os.environ.get("DAYECHO_AUDIO", "1") == "1"
        if self.mode == "mock":
            return
        if self.mode != "live" or self.summary not in ("api", "codex"):
            raise ValueError("启用付费调用需要 DAYECHO_MODE=live 和 DAYECHO_SUMMARY=codex 或 api。")
        if not self.audio_enabled and (self.summary != "codex" or os.environ.get("DAYECHO_AUDIO") != "0"):
            raise ValueError("DAYECHO_AUDIO=0 只适用于 Codex 文字总结。")
        if self.audio_enabled and not os.environ.get("OPENAI_API_KEY", "").strip():
            raise ValueError("未配置 OPENAI_API_KEY。")
        self.seconds = int(os.environ.get("DAYECHO_DAILY_MINUTES", "360")) * 60
        self.calls = int(os.environ.get("DAYECHO_DAILY_SUMMARIES", "24"))
        if not 0 <= self.seconds <= 86400 or not 0 <= self.calls <= 100:
            raise ValueError("请检查每日预算设置。")
        self.ledger = Ledger(state_dir())
        self.digest_lock = threading.Lock()

    def digest(self, data):
        if self.mode == "mock":
            return engine.digest(data, self.summary, None)
        # 同一 Mac 的两次整理不能靠同一份剩余次数同时通过检查。
        with self.digest_lock:
            # Replay a complete earlier result without invoking a provider or reserving budget.
            if time.monotonic() < self.ledger.compat_until:
                try:
                    return engine.digest(data, self.summary, self.cached_summary,
                                         item_size=lambda item, _: len(compact(item)))
                except (CacheMiss, Problem):
                    pass  # Apply normal validation and preflight to the new layout.
            return engine.digest(data, self.summary, self.summarize, self.check_layer)

    def cached_summary(self, material, validate):
        fingerprint = sha(material.encode())
        with self.ledger.lock, closing(sqlite3.connect(self.ledger.db)) as db:
            cached = self.ledger.cached(db, self.summary + ":" + fingerprint)
        if not cached or cached[0] != fingerprint:
            raise CacheMiss
        return validate(cached[1])

    def check_layer(self, materials):
        keys = [self.summary + ":" + sha(material.encode()) for material in materials]
        self.ledger.check_layer(keys, self.calls)

    def summarize(self, material, validate):
        call = engine.codex_digest if self.summary == "codex" else engine.api_digest
        fingerprint = sha(material.encode())
        return self.ledger.run("digest", self.summary + ":" + fingerprint, fingerprint, 1, self.calls,
                               lambda: validate(call(material)))

    def transcribe(self, clip_id, data):
        if self.mode == "live" and not self.audio_enabled:
            raise Problem(403, "仅接收文字，请在 iPhone 本机转写。")
        try:
            uid = str(uuid.UUID(clip_id))
        except (ValueError, TypeError, AttributeError):
            raise Problem(400, "缺少有效的 X-Clip-ID。")
        if self.mode == "mock":
            if data != b"DAYECHO_DEMO_V1":
                raise Problem(403, "演示模式不接收真实音频。")
            return {"text": "【演示】今天的课程结束了，明天九点复习笔记。"}
        seconds = engine.audio_seconds(data)
        return self.ledger.run("audio", uid, sha(data), seconds, self.seconds, lambda: engine.transcribe(data))


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    wbufsize = 16384

    def handle_expect_100(self):
        # Delay the interim response until request_json has verified the headers.
        return True

    def log_message(self, *args):
        pass

    def request_json(self):
        service = self.server.service
        if not hmac.compare_digest(self.headers.get("Authorization", "").encode(), service.auth):
            raise Problem(401, "配对口令无效，请重新配对。")
        if self.command == "GET" and self.path == "/health":
            health = {"mode": service.mode, "summary": service.summary, "audioEnabled": service.audio_enabled}
            if self.headers.get_all("X-DayEcho-Expect", []) == ["100-continue"]:
                health["acceptsContinue"] = True
            if service.mode == "live" and self.headers.get_all("X-DayEcho-Budget", []) == ["1"]:
                try:
                    health["digestBudget"] = service.ledger.budget(service.calls)
                except sqlite3.Error:
                    pass  # 可选读数失败时仍可验证配对。
            return health
        if self.command != "POST" or self.path not in ("/v1/transcribe", "/v1/digest"):
            raise Problem(404, "没有这个接口。")
        audio = self.path == "/v1/transcribe"
        if not audio:
            routes = self.headers.get_all("X-DayEcho-Summary", [])
            # Pin consent to this request, even if the service restarted after /health.
            # Older clients can still use Plan A. API billing always requires a positive match.
            if routes != [service.summary] and (routes or service.summary == "api"):
                raise Problem(409, "汇总方式不符。请更新拾声并在设置中重新确认汇总方式。")
        # 在读取请求体、校验录音或查找缓存之前拒绝，旧客户端也不能绕过。
        if audio and service.mode == "live" and not service.audio_enabled:
            raise Problem(403, "仅接收文字，请在 iPhone 本机转写。")
        if self.headers.get_content_type() != ("audio/mp4" if audio else "application/json"):
            raise Problem(415, "不支持的内容格式。")
        size = self.headers.get("Content-Length", "")
        if (not re.fullmatch("[0-9]{1,9}", size) or self.headers.get("Transfer-Encoding")
                or len(self.headers.get_all("Content-Length")) != 1):
            raise Problem(411, "需要明确的请求长度。")
        if not 0 < int(size) <= (24_000_000 if audio else 3_000_000):
            raise Problem(413, "请求为空或超出单次限制。")
        if audio and service.mode == "mock" and int(size) != len(b"DAYECHO_DEMO_V1"):
            raise Problem(403, "演示模式不接收真实音频。")
        if self.headers.get("Expect", "").lower() == "100-continue" and self.request_version >= "HTTP/1.1":
            super().handle_expect_100()
            self.wfile.flush()
        data = self.rfile.read(int(size))
        if len(data) != int(size):
            raise Problem(400, "收到的内容不完整。")
        if audio:
            return service.transcribe(self.headers.get("X-Clip-ID", ""), data)
        try:
            obj = json.loads(data.decode("utf-8"))
        except (ValueError, RecursionError):
            raise Problem(400, "无法读取 JSON。")
        return service.digest(obj)

    def do_GET(self):
        try:
            payload, code = compact(self.request_json()).encode(), 200
        except Problem as exc:
            payload, code = compact({"error": str(exc)}).encode(), exc.status
        except Exception as exc:
            print("请求处理失败", type(exc).__name__, file=sys.stderr)
            payload, code = compact({"error": "服务异常，请查看 Mac 状态。"}).encode(), 500
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(payload)

    do_POST = do_GET


class Server(ThreadingHTTPServer):
    def __init__(self, host, port, cert=None, key=None, *, service=None):
        self.service = service or Service()
        self.next_cleanup = time.monotonic() + 900
        self.tls = None
        if cert and key:
            self.tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            self.tls.minimum_version = ssl.TLSVersion.TLSv1_2
            self.tls.load_cert_chain(cert, key)
        elif host != "127.0.0.1" or cert or key:
            raise ValueError("局域网必须同时设置 DAYECHO_CERT 和 DAYECHO_KEY 并使用 HTTPS。")
        super().__init__((host, port), Handler)

    def service_actions(self):
        if self.service.mode == "live" and time.monotonic() >= self.next_cleanup:
            if not self.service.ledger.lock.locked():
                self.service.ledger.cleanup()
                self.next_cleanup = time.monotonic() + 900

    def finish_request(self, request, address):
        request.settimeout(30)
        if self.tls:
            with self.tls.wrap_socket(request, server_side=True) as encrypted:
                super().finish_request(encrypted, address)
                # 提前拒绝正文时先发 FIN，防止关闭仍有未读数据的连接时重置已发的 403。
                encrypted.shutdown(socket.SHUT_WR)
        else:
            super().finish_request(request, address)

    def handle_error(self, request, address):
        print("连接中断或握手未完成。", file=sys.stderr)


def run():
    os.umask(0o077)
    host = os.environ.get("DAYECHO_HOST", "127.0.0.1")
    port = int(os.environ.get("DAYECHO_PORT", "8787"))
    with Server(host, port, os.environ.get("DAYECHO_CERT"), os.environ.get("DAYECHO_KEY")) as server:
        print(f"DayEcho · {server.service.mode} · {server.service.summary} · {host}:{port}", flush=True)
        try:
            server.serve_forever()
        finally:
            if server.service.mode == "live":
                server.service.ledger.cleanup()


if __name__ == "__main__":
    try:
        run()
    except KeyboardInterrupt:
        pass
    except ValueError as exc:
        raise SystemExit(str(exc))
