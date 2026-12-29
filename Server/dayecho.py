"""DayEcho 小型个人 HTTPS 服务。Python 3.9+，只使用标准库。"""

import base64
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
from contextlib import closing, contextmanager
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


class InitialBudgetRefusal(Problem):
    """The Mac rejected the first layer before this request could call a provider."""


def busy():
    return Problem(409, "Mac 正在处理其他请求。没有排队或调用新模型，请稍后再问。")


@contextmanager
def model_slot(lock, queue=True):
    if not lock.acquire(blocking=queue):
        raise busy()
    try:
        yield
    finally:
        lock.release()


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

    def check_layer(self, keys, limit, *, first=False):
        with self.lock, closing(sqlite3.connect(self.db)) as db:
            missing = sum(self.cached(db, key) is None for key in set(keys))
            if not missing:
                return  # 全部命中时，下一层可能也已缓存。
            remaining = max(0, limit - self.used(db, dt.date.today().isoformat(), "digest"))
            # 新分组通常还要合并一次。输出长度未知，逐层复核，每次调用仍单独扣减。
            estimate = missing + int(len(keys) > 1)
            if estimate > remaining:
                refusal = InitialBudgetRefusal if first else Problem
                raise refusal(429, f"接下来预计需调用模型 {estimate} 次，Mac 今日还可调用 {remaining} 次。"
                                   "请在「整理范围」减少记录，或明天再试。")

    def run(self, kind, key, fingerprint, units, limit, produce, *, decode_cached=json.loads, cache=True, queue=True):
        with model_slot(self.lock, queue), closing(sqlite3.connect(self.db)) as db:
            today = dt.date.today().isoformat()
            existing = self.cached(db, key) if cache else None
            if existing:
                if existing[0] != fingerprint:
                    raise Problem(409, "录音编号与先前文件不匹配。")
                return decode_cached(existing[1])
            db.execute("BEGIN IMMEDIATE")
            total = self.used(db, today, kind) + units
            if total > limit:
                raise Problem(429, "已达到本机每日预算，明天再试。")
            db.execute("INSERT OR REPLACE INTO usage VALUES (?,?,?)", (today, kind, total))
            db.commit()  # 超时也可能已计费，故失败不退回本地预算。
            result = produce()
            if not cache:
                return result
            if self.ttl:
                db.execute("INSERT OR REPLACE INTO cache VALUES (?,?,?,?)",
                           (key, fingerprint, int(time.time()), compact(result)))
                db.commit()
            else:
                self.memory[key] = (fingerprint, compact(result), time.time())
            return result


class RecentResults:
    """A bounded, process-local copy of completed results. Each use has a separate namespace."""

    MAX_ITEMS = 24
    MAX_BYTES = 8_000_000

    def __init__(self, ttl):
        self.ttl = ttl or 86400  # A zero disk TTL uses the existing memory-only policy.
        self.lock = threading.Lock()
        self.items = {}

    def cleanup(self):
        now = time.time()
        with self.lock:
            for key, (created, _, _) in list(self.items.items()):
                if not 0 <= now - created < self.ttl:
                    del self.items[key]

    def remember(self, key, fingerprint, result):
        payload = compact(result).encode()
        if len(payload) > self.MAX_BYTES:
            return
        self.cleanup()
        with self.lock:
            self.items[key] = (time.time(), fingerprint, payload)
            size = sum(len(item[2]) for item in self.items.values())
            while len(self.items) > self.MAX_ITEMS or size > self.MAX_BYTES:
                size -= len(self.items.pop(next(iter(self.items)))[2])

    def read(self, key):
        self.cleanup()
        with self.lock:
            item = self.items.get(key)
        if item is None:
            return None
        _, fingerprint, payload = item
        return fingerprint, json.loads(payload)

    def find(self, key):
        item = self.read(key)
        if item is not None:
            return {"id": key, "fingerprint": item[0], "digest": item[1]}


class Service:
    def __init__(self):
        token = os.environ.get("DAYECHO_TOKEN", "")
        if not re.fullmatch(r"[A-Za-z0-9_-]{32,128}", token) or len(set(token)) < 10:
            raise ValueError("请用 secrets.token_urlsafe(32) 生成 DAYECHO_TOKEN。")
        self.auth = ("Bearer " + token).encode()
        self.mode = os.environ.get("DAYECHO_MODE", "mock")
        self.summary = "mock" if self.mode == "mock" else os.environ.get("DAYECHO_SUMMARY")
        audio = os.environ.get("DAYECHO_AUDIO", "1")
        self.audio_enabled = self.mode == "live" and audio == "1"
        self.whisper = None
        if self.mode == "mock":
            return
        if self.mode != "live" or self.summary not in ("api", "codex"):
            raise ValueError("启用付费调用需要 DAYECHO_MODE=live 和 DAYECHO_SUMMARY=codex 或 api。")
        if not self.audio_enabled and (self.summary != "codex" or audio not in ("0", "whisper")):
            raise ValueError("DAYECHO_AUDIO=0 或 whisper 只适用于 Codex 文字总结。")
        if audio == "whisper":
            # Plan A's text-only background copy never imports the optional adapter.
            from local_whisper import LocalWhisper
            self.whisper = LocalWhisper()
        if self.audio_enabled and not os.environ.get("OPENAI_API_KEY", "").strip():
            raise ValueError("未配置 OPENAI_API_KEY。")
        self.seconds = int(os.environ.get("DAYECHO_DAILY_MINUTES", "360")) * 60
        self.calls = int(os.environ.get("DAYECHO_DAILY_SUMMARIES", "24"))
        if not 0 <= self.seconds <= 86400 or not 0 <= self.calls <= 100:
            raise ValueError("请检查每日预算设置。")
        self.ledger = Ledger(state_dir())
        self.results = RecentResults(self.ledger.ttl)
        self.answers = RecentResults(600)
        self.digest_lock = threading.Lock()

    def ask(self, data):
        if self.mode != "live" or self.summary != "codex":
            raise Problem(409, "问答仅支持 Mac 上已登录的 Codex 订阅。")
        material = engine.question_material(data)
        key = sha(material.encode())
        # Don't leave a question behind a long journal job. An overlapping request
        # can briefly wait for a completed answer, but cannot start another call.
        fresh = self.digest_lock.acquire(blocking=False)
        if not fresh and not self.digest_lock.acquire(timeout=1):
            raise busy()
        try:
            found = self.answers.read(key)
            if found:
                return found[1]
            if not fresh:
                raise busy()
            # One shared daily call, with no question, quote or response in the disk cache.
            answer = self.ledger.run("digest", "ask:" + key, key, 1, self.calls,
                                     lambda: engine.codex_answer(material), cache=False, queue=False)
            self.answers.remember(key, key, answer)
            return answer
        finally:
            self.digest_lock.release()

    def digest(self, data, result_id=None, fingerprint=None):
        if self.mode == "mock":
            return engine.digest(data, self.summary, None)
        # A Wi-Fi handoff shares this lock and the result window with the new listener.
        with self.digest_lock:
            if result_id:
                previous = self.results.find(result_id)
                if previous:
                    if previous["fingerprint"] != fingerprint:
                        raise Problem(409, "这次提交的内容已变化，请重新核对。")
                    return previous["digest"]
            result = self._generate(data)
            if result_id:
                self.results.remember(result_id, fingerprint, result)
            return result

    def _generate(self, data):
        # Replay a complete earlier result without invoking a provider or reserving budget.
        if time.monotonic() < self.ledger.compat_until:
            try:
                return engine.digest(data, self.summary, self.cached_summary,
                                     item_size=lambda item, _: len(compact(item)))
            except CacheMiss:
                pass
            except Problem as exc:
                # The old layout may exceed its size limit. A corrupt hit must never trigger a paid retry.
                if exc.status != 422:
                    raise
        return engine.digest(data, self.summary, self.summarize, self.check_layer)

    def cached_summary(self, material, validate):
        fingerprint = sha(material.encode())
        with self.ledger.lock, closing(sqlite3.connect(self.ledger.db)) as db:
            cached = self.ledger.cached(db, self.summary + ":" + fingerprint)
        if not cached:
            raise CacheMiss
        if cached[0] != fingerprint:
            raise Problem(502, "缓存摘要与当前材料不匹配。")
        return validate(cached[1])

    def check_layer(self, materials, *, first=False):
        keys = [self.summary + ":" + sha(material.encode()) for material in materials]
        self.ledger.check_layer(keys, self.calls, first=first)

    def summarize(self, material, validate):
        call = engine.codex_digest if self.summary == "codex" else engine.api_digest
        fingerprint = sha(material.encode())
        return self.ledger.run("digest", self.summary + ":" + fingerprint, fingerprint, 1, self.calls,
                               lambda: validate(call(material)), decode_cached=validate)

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
        # An empty transcript is still a completed, potentially billable call. Keep
        # its receipt so a retry cannot spend the same minutes again while cached.
        result = self.ledger.run("audio", uid, sha(data), seconds, self.seconds, lambda: engine.transcribe(data))
        if not isinstance(result, dict) or not isinstance(result.get("text"), str):
            raise Problem(502, "转写结果无效，请先回听或在 iPhone 上转写。")
        if not result["text"].strip():
            raise Problem(422, "云端未识别到文字。缓存期间重试会得到相同结果，请先回听或在 iPhone 上转写。")
        return result


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    wbufsize = 16384

    def handle_expect_100(self):
        # Delay the interim response until request_json has verified the headers.
        return True

    def log_message(self, *args):
        pass

    def result_id(self, service):
        values = self.headers.get_all("X-DayEcho-Result-ID", [])
        if not values:
            return None
        if service.mode != "live" or self.headers.get_all("X-DayEcho-Summary", []) != [service.summary]:
            raise Problem(409, "Mac 汇总方式已改变，请重新核对。")
        try:
            value = uuid.UUID(values[0])
        except ValueError:
            value = None
        if not value or value.version != 4 or len(values) != 1 or values[0].lower() != str(value):
            raise Problem(400, "整理结果编号无效。")
        return str(value)

    def request_json(self):
        service = self.server.service
        if not hmac.compare_digest(self.headers.get("Authorization", "").encode(), service.auth):
            raise Problem(401, "配对口令无效，请重新配对。")
        if self.command == "GET" and self.path == "/health":
            health = {"mode": service.mode, "summary": service.summary, "audioEnabled": service.audio_enabled}
            if service.whisper is not None:
                health["localWhisper"] = "small-v1"
            if (service.mode == "live" and service.summary == "codex" and
                    self.headers.get_all("X-DayEcho-Questions", []) == ["1"]):
                health["questions"] = True
            if service.mode == "live" and self.headers.get_all("X-DayEcho-Results", []) == ["1"]:
                health["resultLookup"] = True
            if self.headers.get_all("X-DayEcho-Expect", []) == ["100-continue"]:
                health["acceptsContinue"] = True
            if service.mode == "live" and self.headers.get_all("X-DayEcho-Budget", []) == ["1"]:
                try:
                    health["digestBudget"] = service.ledger.budget(service.calls)
                except sqlite3.Error:
                    pass  # 可选读数失败时仍可验证配对。
            return health
        if self.command == "GET" and self.path == "/v1/digest-result":
            key = self.result_id(service)
            if not key or self.headers.get("Transfer-Encoding") or self.headers.get_all("Content-Length", []) not in ([], ["0"]):
                raise Problem(400, "取回结果只需编号，不接收正文。")
            # Never submit text, reserve budget or call a provider on lookup, including a miss.
            result = service.results.find(key)
            if result is None:
                raise Problem(404, "Mac 暂无可取回的结果。可能仍在整理，或服务已重启、结果已过期。")
            return result
        if self.command != "POST" or self.path not in ("/v1/transcribe", "/v1/mac-transcribe", "/v1/digest", "/v1/ask"):
            raise Problem(404, "没有这个接口。")
        local = self.path == "/v1/mac-transcribe"
        audio = local or self.path == "/v1/transcribe"
        # Never route a one-time local request to a paid provider, even if the
        # Mac has changed mode since the phone checked its capabilities.
        if local:
            if (service.whisper is None or self.headers.get_all("X-DayEcho-Whisper", []) != ["small-v1"]
                    or "X-DayEcho-Summary" in self.headers or "X-DayEcho-Result-ID" in self.headers):
                raise Problem(403, "请在 Mac 启动本机 Whisper 模式，并单独确认这次转写。")
            ids = self.headers.get_all("X-Clip-ID", [])
            try:
                uid = str(uuid.UUID(ids[0])) if len(ids) == 1 else None
            except ValueError:
                uid = None
            if not uid or uid != ids[0].lower():
                raise Problem(400, "录音编号无效。")
        elif "X-DayEcho-Whisper" in self.headers:
            raise Problem(409, "本机转写请求与接口不匹配。")
        asking = self.path == "/v1/ask"
        if asking and (service.mode != "live" or service.summary != "codex" or
                       self.headers.get_all("X-DayEcho-Summary", []) != ["codex"] or
                       "X-DayEcho-Result-ID" in self.headers):
            raise Problem(409, "问答仅支持已确认的 Codex 订阅，请检查 Mac 服务。")
        result_id = None if audio or asking else self.result_id(service)
        if not audio:
            routes = self.headers.get_all("X-DayEcho-Summary", [])
            # Pin consent to this request, even if the service restarted after /health.
            # Older clients can still use Plan A. API billing always requires a positive match.
            if routes != [service.summary] and (routes or service.summary == "api"):
                raise Problem(409, "汇总方式不符。请更新拾声并在设置中重新确认汇总方式。")
        # 在读取请求体、校验录音或查找缓存之前拒绝，旧客户端也不能绕过。
        if audio and not local and service.mode == "live" and not service.audio_enabled:
            raise Problem(403, "仅接收文字，请在 iPhone 本机转写。")
        if self.headers.get_content_type() != ("audio/mp4" if audio else "application/json"):
            raise Problem(415, "不支持的内容格式。")
        size = self.headers.get("Content-Length", "")
        if (not re.fullmatch("[0-9]{1,9}", size) or self.headers.get("Transfer-Encoding")
                or len(self.headers.get_all("Content-Length")) != 1):
            raise Problem(411, "需要明确的请求长度。")
        maximum = 24_000_000 if audio else (65_536 if asking else 3_000_000)
        if not 0 < int(size) <= maximum:
            raise Problem(413, "请求为空或超出单次限制。")
        if audio and service.mode == "mock" and int(size) != len(b"DAYECHO_DEMO_V1"):
            raise Problem(403, "演示模式不接收真实音频。")
        if self.headers.get("Expect", "").lower() == "100-continue" and self.request_version >= "HTTP/1.1":
            super().handle_expect_100()
            self.wfile.flush()
        data = self.rfile.read(int(size))
        if len(data) != int(size):
            raise Problem(400, "收到的内容不完整。")
        if local:
            return {"id": uid, "segments": service.whisper.transcribe(data)}
        if audio:
            return service.transcribe(self.headers.get("X-Clip-ID", ""), data)
        try:
            obj = json.loads(data.decode("utf-8"))
        except (ValueError, RecursionError):
            raise Problem(400, "无法读取 JSON。")
        if asking:
            return service.ask(obj)
        if result_id:
            digest = base64.b64encode(hashlib.sha256(data).digest()).decode("ascii")
            return service.digest(obj, result_id, digest)
        return service.digest(obj)

    def do_GET(self):
        try:
            payload, code = compact(self.request_json()).encode(), 200
        except Problem as exc:
            reply = {"error": str(exc)}
            if isinstance(exc, InitialBudgetRefusal):
                reply["submitted"] = False
            payload, code = compact(reply).encode(), exc.status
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
                self.service.results.cleanup()
                self.service.answers.cleanup()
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
