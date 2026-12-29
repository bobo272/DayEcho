"""独立集成测试。仅连接本机临时端口，禁用真实凭据、模型、剪贴板。"""

import base64
import concurrent.futures
import hashlib
from contextlib import nullcontext
import http.client
import json
import os
import secrets
import ssl
import subprocess
import tempfile
import threading
import unittest
import uuid
import wave
from pathlib import Path
from unittest.mock import patch, Mock

import dayecho
import check_mac
import engine
import launcher
import plan_a


class DayEchoTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name)
        env = patch.dict(os.environ, {"DAYECHO_STATE": str(self.path),
                                      "DAYECHO_TOKEN": secrets.token_urlsafe(32)}, clear=True)
        env.start()
        self.addCleanup(env.stop)
        self.uid = str(uuid.uuid4())
        self.case = {"date": "2026-12-31", "clips": [{"time": "18:00", "id": self.uid, "text": "明天复习。"}]}

    def start(self):
        _, pin = launcher.credentials(self.path, "127.0.0.1", 8787)
        cert = os.environ["DAYECHO_CERT"]
        self.context = ssl.create_default_context(cafile=cert)
        self.assertEqual(dayecho.sha(ssl.PEM_cert_to_DER_cert(Path(cert).read_text())), pin)
        self.server = dayecho.Server("127.0.0.1", 0, cert, os.environ["DAYECHO_KEY"])
        self.addCleanup(self.server.server_close)
        threading.Thread(target=self.server.serve_forever, args=(0.03,), daemon=True).start()
        self.addCleanup(self.server.shutdown)

    def request(self, path, body=None, authorize=True, summary=None, budget=False, extra=None):
        conn = http.client.HTTPSConnection(*self.server.server_address, context=self.context, timeout=10)
        try:
            headers = {"Content-Type": "audio/mp4", "X-Clip-ID": self.uid}
            if authorize:
                headers["Authorization"] = "Bearer " + os.environ["DAYECHO_TOKEN"]
            if summary is not None:
                headers["X-DayEcho-Summary"] = summary
            if budget:
                headers["X-DayEcho-Budget"] = "1"
            headers.update(extra or {})
            if isinstance(body, dict):
                headers["Content-Type"] = "application/json"
                body = engine.compact(body).encode()
            conn.request("GET" if body is None else "POST", path, body, headers)
            response = conn.getresponse()
            return response.status, json.loads(response.read())
        finally:
            conn.close()

    def before_body(self, path, size, *, summary="codex", authorized=True, extra=None):
        # An upload client waits for 100 Continue. It will send no body on rejection.
        conn = http.client.HTTPSConnection(*self.server.server_address, context=self.context, timeout=3)
        try:
            headers = {"Content-Type": "audio/mp4" if path.endswith("transcribe") else "application/json",
                       "X-DayEcho-Summary": summary, "Content-Length": str(size), "Expect": "100-continue"}
            if summary is None:
                del headers["X-DayEcho-Summary"]
            headers.update(extra or {})
            if authorized:
                headers["Authorization"] = "Bearer " + os.environ["DAYECHO_TOKEN"]
            conn.request("POST", path, headers=headers)
            with conn.sock.makefile("rb") as reply:
                return int(reply.readline(256).split()[1])
        finally:
            conn.close()

    def live(self):
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", OPENAI_API_KEY="test-only")

    def test_default_rejects_remote_plaintext_and_missing_key(self):
        with self.assertRaises(ValueError):
            dayecho.Server("0.0.0.0", 0)
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex")
        with self.assertRaises(ValueError):
            dayecho.Service()
        os.environ["DAYECHO_TOKEN"] = "short"
        with self.assertRaises(ValueError):
            dayecho.Service()

    def test_tls_demo(self):
        self.start()
        with patch("engine.api", side_effect=AssertionError), patch("engine.codex_digest", side_effect=AssertionError):
            self.assertEqual(self.request("/health", authorize=False)[0], 401)
            self.assertEqual(self.request("/health"), (200, {"mode": "mock", "summary": "mock", "audioEnabled": False}))
            self.assertEqual(self.request("/v1/transcribe", b"not a recording")[0], 403)
            self.assertEqual(self.request("/v1/transcribe", b"DAYECHO_DEMO_V1")[0], 200)
            self.assertEqual(self.request("/v1/digest", {})[0], 422)
            status, result = self.request("/v1/digest", self.case)
            self.assertEqual(status, 200)
            self.assertEqual(result["plan"][0]["start"], "2027-01-01 09:00")
            self.assertEqual(result["tasks"][0]["sourceIDs"], [self.uid])

    def test_text_only_live(self):
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="0")
        self.start()
        self.assertEqual(self.request("/health"), (200, {"mode": "live", "summary": "codex", "audioEnabled": False}))
        result = engine.digest(self.case, "mock", None)
        with patch("engine.api") as api, patch("engine.audio_seconds") as parser, \
                patch("engine.codex_digest", return_value=engine.compact(result)) as cli:
            for data in (b"DAYECHO_DEMO_V1", b"    ftyp", b""):
                self.assertEqual(self.request("/v1/transcribe", data)[0], 403)
            with self.assertRaises(engine.Problem):
                self.server.service.transcribe(self.uid, b"sample")
            self.assertEqual(self.request("/v1/digest", self.case), (200, result))
            api.assert_not_called()
            parser.assert_not_called()
            cli.assert_called_once()

    def question(self):
        return {"question": "离散数学作业什么时候交？",
                "sources": [{"id": "S1", "recorded": "2026-12-26 10:20:00", "text": "离散数学作业改到周五晚八点交。"},
                            {"id": "S2", "recorded": "2026-12-24 09:00:00", "text": "最初说的是周四。"}]}

    def test_question_budget_only_once_on_concurrent_replay_and_no_disk_cache(self):
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="0",
                          DAYECHO_DAILY_SUMMARIES="1", DAYECHO_CACHE_HOURS="24")
        self.start()
        self.assertNotIn("questions", self.request("/health")[1])
        self.assertTrue(self.request("/health", extra={"X-DayEcho-Questions": "1"})[1]["questions"])
        data = self.question()
        result = {"points": [{"answer": "后来改到周五晚上八点。", "sourceID": "S1", "quote": "改到周五晚八点交"}]}
        with patch("engine.api", side_effect=AssertionError) as api, \
                patch("engine._codex_json", return_value=engine.compact(result)) as cli, \
                concurrent.futures.ThreadPoolExecutor(2) as pool:
            for response in pool.map(lambda _: self.request("/v1/ask", data, summary="codex"), range(2)):
                self.assertEqual(response, (200, result))
            # The client can reorder JSON object fields without spending another call.
            shuffled = dict(reversed(list(data.items())))
            self.assertEqual(self.request("/v1/ask", shuffled, summary="codex"), (200, result))
            cli.assert_called_once_with(engine.compact(data), engine.ANSWER_RULES, engine.ANSWER_SCHEMA)
            api.assert_not_called()
            self.assertEqual(self.request("/health", budget=True)[1]["digestBudget"]["used"], 1)
            self.assertEqual(self.request("/v1/ask", dict(data, question="另一个问题"), summary="codex")[0], 429)
            self.assertEqual(self.request("/v1/digest", self.case, summary="codex")[0], 429)
            service = self.server.service
            self.assertFalse(service.results.items)
            self.assertFalse(service.ledger.memory)
            disk = service.ledger.db.read_bytes()
            for text in (data["question"], data["sources"][0]["text"], result["points"][0]["answer"]):
                self.assertNotIn(text.encode(), disk)
            # An expired answer cannot be retrieved after the daily budget runs out.
            service.answers.ttl = 0
            self.assertEqual(self.request("/v1/ask", data, summary="codex")[0], 429)
            self.assertEqual(cli.call_count, 1)

    def test_question_never_waits_in_the_model_queue_or_reserves_a_late_call(self):
        self.live()
        service = dayecho.Service()
        with patch("engine._codex_json", side_effect=AssertionError) as cli:
            for lock in (service.digest_lock, service.ledger.lock):
                with lock, self.assertRaises(dayecho.Problem) as failure:
                    service.ask(self.question())
                self.assertEqual(failure.exception.status, 409)
            self.assertEqual(service.ledger.budget(service.calls)["used"], 0)
            cli.assert_not_called()

    def test_question_requires_codex_even_before_accepting_body(self):
        self.live()
        self.start()
        data = self.question()
        with patch("engine._codex_json", side_effect=AssertionError) as cli, \
                patch("engine.api", side_effect=AssertionError) as api:
            self.assertEqual(self.before_body("/v1/ask", 100, authorized=False), 401)
            self.assertEqual(self.before_body("/v1/ask", 100, summary="api"), 409)
            self.assertEqual(self.before_body("/v1/ask", 65537), 413)
            self.assertEqual(self.request("/v1/ask", data)[0], 409)
            self.assertEqual(self.request("/v1/ask", data, summary="codex",
                                          extra={"X-DayEcho-Result-ID": self.uid})[0], 409)
            self.server.service.summary = "api"
            self.assertNotIn("questions", self.request("/health", extra={"X-DayEcho-Questions": "1"})[1])
            self.assertEqual(self.before_body("/v1/ask", 100), 409)
            self.assertEqual(self.before_body("/v1/ask", 100, summary="api"), 409)
            self.assertEqual(self.request("/health", budget=True)[1]["digestBudget"]["used"], 0)
            cli.assert_not_called()
            api.assert_not_called()

    def test_question_rejects_unreviewed_fields_and_invalid_excerpts_without_reserving_budget(self):
        self.live()
        service = dayecho.Service()
        data = self.question()
        sample = data["sources"][0]
        invalid = [None, [], {}, dict(data, history="other"), dict(data, question=" \t"),
                   dict(data, question="问" * 400), dict(data, sources=[]), dict(data, sources=[sample] * 6),
                   dict(data, sources=[sample, sample]), dict(data, sources=[False])]
        for update in ({"id": self.uid}, {"id": "S3"}, {"recorded": "2026-02-29 09:00:00"},
                       {"text": ""}, {"text": "x" * 2049}, {"text": "\ud800"}, {"path": "/tmp"}):
            invalid.append(dict(data, sources=[dict(sample, **update)]))
        with patch("engine._codex_json", side_effect=AssertionError) as cli:
            for case in invalid:
                with self.assertRaises(engine.Problem) as failure:
                    service.ask(case)
                self.assertEqual(failure.exception.status, 400)
            self.assertEqual(service.ledger.budget(service.calls)["used"], 0)
            cli.assert_not_called()

    def test_question_rejects_mismatched_and_fabricated_quotes_and_accepts_abstention(self):
        material = engine.question_material(self.question())
        point = {"answer": "周五。", "quote": "周五晚八点", "sourceID": "S1"}
        broken = [{"sourceID": "S3"}, {"sourceID": "S2"}, {"quote": "周五晚上八点"},
                  {"answer": " "}, {"quote": "周"}, {"quote": ["八点"]}, {"action": "run"}]
        with patch("engine._codex_json") as cli:
            for value in ([{"points": [point, dict(point, **update)]} for update in broken] +
                          [None, [], {}, {"points": "yes"}, {"points": [point] * 4}, {"points": [], "extra": "ok"}]):
                cli.return_value = engine.compact(value)
                with self.assertRaises(engine.Problem) as failure:
                    engine.codex_answer(material)
                self.assertEqual(failure.exception.status, 502)
            cli.return_value = '{"points":[]}'
            self.assertEqual(engine.codex_answer(material), {"points": []})
            data = self.question()
            data["sources"][0]["text"] = "甲" * 161
            cli.return_value = engine.compact({"points": [dict(point, quote="甲" * 161)]})
            with self.assertRaises(engine.Problem):
                engine.codex_answer(engine.question_material(data))

    def test_question_never_runs_on_demo_service(self):
        self.start()
        self.assertNotIn("questions", self.request("/health", extra={"X-DayEcho-Questions": "1"})[1])
        self.assertEqual(self.before_body("/v1/ask", 100), 409)
        with self.assertRaises(engine.Problem) as failure:
            self.server.service.ask(self.question())
        self.assertEqual(failure.exception.status, 409)

    def test_recover_a_completed_journal_without_a_body_or_new_charge(self):
        self.live()
        self.start()
        key = str(uuid.uuid4())
        hint = {"X-DayEcho-Results": "1"}
        headers = {"X-DayEcho-Result-ID": key.upper()}
        self.assertNotIn("resultLookup", self.request("/health")[1])
        self.assertTrue(self.request("/health", extra=hint)[1]["resultLookup"])
        result = engine.digest(self.case, "mock", None)
        fingerprint = base64.b64encode(hashlib.sha256(engine.compact(self.case).encode()).digest()).decode()
        with patch("engine.codex_digest", return_value=engine.compact(result)) as cli, \
                patch("engine.api", side_effect=AssertionError):
            for _ in range(2):
                self.assertEqual(self.request("/v1/digest", self.case, summary="codex", extra=headers), (200, result))
            for _ in range(2):
                self.assertEqual(self.request("/v1/digest-result", summary="codex", extra=headers),
                                 (200, {"id": key, "fingerprint": fingerprint, "digest": result}))
            changed = dict(self.case, date="2026-12-30")
            self.assertEqual(self.request("/v1/digest", changed, summary="codex", extra=headers)[0], 409)
            self.assertEqual(self.request("/health", budget=True)[1]["digestBudget"]["used"], 1)
            cli.assert_called_once()
        # Moving a listener retains the service. A fresh process has no lookup table on disk.
        service = self.server.service
        with dayecho.Server("127.0.0.1", 0, service=service) as other:
            self.assertEqual(other.service.results.find(key)["digest"], result)
        self.assertIsNone(dayecho.Service().results.find(key))

    def test_result_lookup_requires_current_approval_and_never_generates(self):
        self.live()
        self.start()
        headers = {"X-DayEcho-Result-ID": str(uuid.uuid4())}
        path = "/v1/digest-result"
        with patch.object(self.server.service, "digest", side_effect=AssertionError) as calls:
            self.assertEqual(self.request(path, authorize=False, summary="codex", extra=headers)[0], 401)
            self.assertEqual(self.request(path, summary="api", extra=headers)[0], 409)
            self.assertEqual(self.request(path, summary="codex")[0], 400)
            self.assertEqual(self.request(path, summary="codex", extra={"X-DayEcho-Result-ID": "ignored"})[0], 400)
            self.assertEqual(self.request(path, summary="codex", extra=headers)[0], 404)
            self.assertEqual(self.request(path, self.case, summary="codex", extra=headers)[0], 404)
            calls.assert_not_called()
        self.assertEqual(self.request("/health", budget=True)[1]["digestBudget"]["used"], 0)

    def test_result_lookup_during_a_slow_model_does_not_wait_or_submit(self):
        self.live()
        self.start()
        headers = {"X-DayEcho-Result-ID": str(uuid.uuid4())}
        result = engine.digest(self.case, "mock", None)
        started, finish = threading.Event(), threading.Event()

        def paused(_):
            started.set()
            if not finish.wait(4):
                raise AssertionError("timeout")
            return engine.compact(result)

        with patch("engine.codex_digest", side_effect=paused) as cli, concurrent.futures.ThreadPoolExecutor(1) as pool:
            sending = pool.submit(self.request, "/v1/digest", self.case, summary="codex", extra=headers)
            try:
                self.assertTrue(started.wait(2))
                self.assertEqual(self.request("/v1/digest-result", summary="codex", extra=headers)[0], 404)
            finally:
                finish.set()
            self.assertEqual(sending.result(), (200, result))
            self.assertEqual(self.request("/v1/digest-result", summary="codex", extra=headers)[1]["digest"], result)
            cli.assert_called_once()

    def test_recent_journal_memory_and_time_bounds(self):
        store = dayecho.RecentResults(90)
        store.MAX_ITEMS = 2
        value = {"journal": "中文"}
        store.MAX_BYTES = 2 * len(engine.compact(value).encode())
        with patch("dayecho.time.time", return_value=100):
            for key in ("a", "b", "c"):
                store.remember(key, "test", value)
            self.assertIsNone(store.find("a"))
            self.assertIsNotNone(store.find("b"))
            store.remember("d", "test", {"journal": "text" * 6})
            self.assertIsNone(store.find("c"))
            self.assertIsNotNone(store.find("d"))
            store.remember("huge", "test", {"journal": "text" * 100})
            self.assertIsNone(store.find("huge"))
        with patch("dayecho.time.time", return_value=190):
            self.assertIsNone(store.find("d"))
            self.assertFalse(store.items)

    def test_sorted_non_overlapping_plan_until_midnight(self):
        def slot(title, time, minutes):
            return {"title": title, "start": "2027-01-01 " + time, "minutes": minutes}
        first = slot("课程", "09:00", 30)
        second = slot("课后", "09:30", 30)
        end = slot("复盘", "23:45", 15)
        items = [second, first, slot("冲突", "09:20", 20), slot("跨日", "23:30", 31), end, first,
                 slot("无效", "25:01", 35), slot(" ", "14:00", 20), slot("无效", "14:00", True)]
        raw = {"journal": "原日志", "notes": [], "tasks": [], "plan": items}
        checked = engine.checked(raw, set(), "2027-01-01")
        self.assertEqual(checked["plan"], [first, second, end])
        self.assertEqual(checked["journal"], "原日志")

    def test_sourced_dates_and_next_day_suggestions_across_year_end(self):
        def event(start, quote):
            return dict(title="课程", start=start, minutes=30,
                        evidence=dict(sourceID=self.uid, quote=quote))

        today = event("2026-12-31 19:00", "今天晚上七点开会")
        tomorrow = event("2027-01-01 08:15", "元旦上午八点十五上课")
        later = event("2027-01-07 08:15", "一月七日八点十五上课")
        suggestion = dict(title="预习", start="2027-01-01 08:00", minutes=30, evidence=None)
        legacy = dict(title="复习", start="2027-01-01 08:45", minutes=30)
        self.case["clips"][0]["text"] = "。".join(e["evidence"]["quote"] for e in (today, tomorrow, later))
        raw = dict(journal="课表", notes=[], tasks=[], plan=[
            later, suggestion, today, tomorrow, legacy, tomorrow, dict(later, evidence=None),
            dict(today, start="2026-12-30 19:00"), dict(legacy, start="2027-01-03 07:00"),
            dict(today, start="2026-12-31 23:45"), dict(later, minutes=481)])
        result = engine.digest(self.case, "api", lambda _, check: check(engine.compact(raw)))
        self.assertEqual(result["plan"], [today, tomorrow, legacy, later])

    def test_bad_plan_evidence_drops_only_its_event(self):
        quote = "明天上午九点讨论 S1 " + "📅" * 148
        self.assertEqual(len(quote), 160)
        self.case["clips"][0]["text"] = quote + "。"
        self.case["clips"].append(dict(id="other", time="18:01", text="无关材料"))
        raw = engine.digest(self.case, "mock", None)
        event = raw["plan"][0]
        raw["plan"] = [dict(event, title="错误", evidence=dict(sourceID=source, quote=q))
                       for source, q in [("S1", quote + "。"), ("S1", "明天上"), ("S1", "明天九点讨论"),
                                         ("S1", None), ("S2", quote), ("S3", quote), (self.uid, quote),
                                         (["S1"], quote)]]
        raw["plan"].append(dict(event, evidence=dict(sourceID="S1", quote="  " + quote + "\n")))
        for item in raw["notes"] + raw["tasks"]:
            item["sourceIDs"] = ["S1"]

        def generate(material, check):
            _, restore = engine.model_material(material)
            return check(restore(engine.compact(raw)))

        result = engine.digest(self.case, "api", generate)
        self.assertEqual(result["plan"], [dict(event, evidence=dict(sourceID=self.uid, quote=quote))])
        self.assertEqual(result["notes"][0]["sourceIDs"], [self.uid])
        self.assertEqual(result["tasks"][0]["sourceIDs"], [self.uid])
        self.assertEqual(engine.model_size(result, "summaries"),
                         len(engine.compact(result)) + 3 * (5 - len(self.uid)))

    def test_only_this_batch_can_supply_evidence_across_two_merge_levels(self):
        quote = "一月三日上午九点开会，带上作业"
        self.case["clips"][0]["text"] = "甲" * 60000 + quote
        event = dict(title="开会", start="2027-01-03 09:00", minutes=30,
                     evidence=dict(sourceID="S1", quote=quote))
        seen = []

        def generate(material, check):
            short, restore = engine.model_material(material)
            self.assertNotIn(self.uid, short)
            plan = [event]
            if "summaries" in json.loads(short):
                plan = [dict(event, minutes=15), dict(event, start="2027-01-02 09:00"),
                        dict(event, evidence=dict(sourceID="S1", quote=quote[:-4])), event]
            raw = engine.compact(dict(journal="会议", notes=[], tasks=[], plan=plan))
            result = check(restore(raw))
            seen.append(bool(result["plan"]))
            return result

        result = engine.digest(self.case, "api", generate, item_size=lambda *_: 21000)
        self.assertEqual(seen, [False, False, False, True, False, True, True])
        self.assertEqual(result["plan"], [dict(event, evidence=dict(sourceID=self.uid, quote=quote))])

    def test_cache_revalidates_plan_quotes_against_batch_without_rebilling(self):
        self.live()
        old = engine.digest(self.case, "mock", None)
        del old["plan"][0]["evidence"]
        forged = dict(old["plan"][0], start="2027-01-02 12:00",
                      evidence=dict(sourceID=self.uid, quote="后天中午十二点开会"))
        cached = dict(old, plan=old["plan"] + [forged])
        with patch("engine.codex_digest", return_value="{}") as cli:
            with patch("engine.checked", return_value=cached):
                dayecho.Service().digest(self.case)
            reopened = dayecho.Service()
            reopened.calls = 0
            self.assertEqual(reopened.digest(self.case), old)
            cli.assert_called_once()

    def test_plan_a_job_has_no_credentials(self):
        os.environ.update(OPENAI_API_KEY="test-key", PATH="/usr/bin:/bin")
        job = plan_a.job(self.path, "192.168.1.2")
        self.assertTrue(job["RunAtLoad"])
        self.assertTrue(job["KeepAlive"])
        self.assertNotIn("192.168.1.2", str(job))
        self.assertIn("-i", job["ProgramArguments"])
        self.assertNotIn("test-key", str(job))
        self.assertNotIn(os.environ["DAYECHO_TOKEN"], str(job))

    def test_mac_check_does_not_print_secrets_or_contact_a_model(self):
        host = "192.168.12.9"
        _, pin = launcher.credentials(self.path, host, 8787)
        original = (self.path / "pair.json").read_bytes()
        info = dict(plan_a.HEALTH, digestBudget={"used": 4, "limit": 24})
        with patch("plan_a.control", return_value=True), patch("plan_a.current_network", return_value=(host, "en0")), \
                patch("plan_a.service_info", return_value=info), patch("check_mac.visible", return_value=True), \
                patch("plan_a.codex_signed_in", return_value=True), patch("builtins.print") as out, \
                patch("engine.api", side_effect=AssertionError), patch("engine.codex_digest", side_effect=AssertionError):
            self.assertTrue(check_mac.check(self.path))
            log = str(out.call_args_list)
            self.assertIn("还可调用 20 次", log)
            for private in (host, pin, os.environ["DAYECHO_TOKEN"], str(self.path)):
                self.assertNotIn(private, log)
        self.assertEqual((self.path / "pair.json").read_bytes(), original)

    def test_mac_check_rejects_offline_stale_address_and_unsafe_file(self):
        with patch("plan_a.control", return_value=True), patch("builtins.print"), \
                patch("plan_a.current_network", return_value=None) as lookup, \
                patch("plan_a.service_info", side_effect=AssertionError):
            self.assertFalse(check_mac.check(self.path))
            lookup.return_value = ("10.0.0.1", "en0")
            self.assertFalse(check_mac.check(self.path))
            launcher.credentials(self.path, "10.0.0.2", 8787)
            self.assertFalse(check_mac.check(self.path))
            lookup.return_value = ("10.0.0.2", "en0")
            (self.path / "pair.json").chmod(0o644)
            self.assertFalse(check_mac.check(self.path))

    def test_mac_check_matches_only_local_service(self):
        pin = "abcd" * 16
        line = ("12:00:01.000 Add 2 1 local. _dayecho._tcp. DayEcho-" + pin[:16] + "\n").encode()
        with patch("check_mac.subprocess.run", side_effect=subprocess.TimeoutExpired("dns-sd", 3, output=line)):
            self.assertTrue(check_mac.visible("en0", pin))
            self.assertFalse(check_mac.visible("en0", "0" * 64))
        with patch("check_mac.subprocess.run", side_effect=OSError):
            self.assertFalse(check_mac.visible("en0", pin))

    def test_plan_a_forces_subscription(self):
        os.environ.update(OPENAI_API_KEY="test-key", DAYECHO_HOST="127.0.0.1",
                          DAYECHO_AUDIO="1", DAYECHO_SUMMARY="api")
        with patch("plan_a.current_network", side_effect=[None, ("192.168.0.11", "en0"),
                ("10.0.0.3", "en1"), KeyboardInterrupt]), patch("plan_a.listen") as listen, \
                patch("dayecho.Server") as server, patch("plan_a.time.sleep"):
            with self.assertRaises(KeyboardInterrupt):
                plan_a.serve()
            self.assertEqual([call.args[0] for call in server.call_args_list], ["192.168.0.11", "10.0.0.3"])
            self.assertIs(server.call_args_list[0].kwargs["service"], server.call_args_list[1].kwargs["service"])
            self.assertEqual(listen.call_count, 2)
        self.assertNotIn("OPENAI_API_KEY", os.environ)
        service = dayecho.Service()
        self.assertEqual(service.summary, "codex")
        self.assertFalse(service.audio_enabled)

    def test_rebind_preserves_identity_and_handles_previous_san(self):
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="0")
        launcher.credentials(self.path, "192.168.1.7", 8787)
        saved = self.path / "pair.json"
        before = json.loads(saved.read_text())
        self.start()
        host, port = self.server.server_address
        launcher.credentials(self.path, host, port)
        self.assertEqual(json.loads(saved.read_text()), dict(before, url=f"https://{host}:{port}"))
        self.assertTrue(plan_a.health(self.path, host, port))
        saved.write_text(json.dumps(dict(before, url=f"https://{host}:{port}", pin="0"*64)))
        with patch("http.client.HTTPSConnection.request") as request:
            self.assertFalse(plan_a.health(self.path, host, port))
            request.assert_not_called()

    def test_bonjour_scoped_and_no_token(self):
        with patch("plan_a.subprocess.Popen") as popen:
            plan_a.advertise("en2", "10.1.2.3", "a"*64)
            args = popen.call_args.args[0]
            self.assertEqual(args[1:], ["-i", "en2", "-R", "DayEcho-"+("a"*16), "_dayecho._tcp.",
                                       "local.", "8787", "v=1", "addr=10.1.2.3"])
            self.assertNotIn(os.environ["DAYECHO_TOKEN"], str(popen.call_args))

    def test_serve_keeps_paired_service_across_interface_changes(self):
        networks = [("10.2.3.4", "en0"), ("192.168.1.3", "en9")]
        published = []

        def inspect_pair(_, network, pin):
            pair = launcher.read_pair(self.path)
            self.assertTrue(pair["pin"] == pin)
            self.assertEqual(pair["url"], f"https://{network[0]}:{plan_a.PORT}")
            published.append((network, pair))

        changes = [networks[0], None, networks[1], KeyboardInterrupt]
        with patch("plan_a.network_or_wait", side_effect=changes), \
             patch("dayecho.Server") as bind, patch("plan_a.listen", side_effect=inspect_pair), \
             patch("plan_a.os.umask"), self.assertRaises(KeyboardInterrupt):
            plan_a.serve()
        self.assertEqual([network for network, _ in published], networks)
        self.assertTrue(all(published[0][1][k] == published[1][1][k] for k in ("pin", "token")))
        self.assertEqual(bind.call_count, 2)
        first, second = [call.kwargs["service"] for call in bind.call_args_list]
        self.assertIsInstance(first, dayecho.Service)
        self.assertIs(first, second)
        self.assertFalse(second.audio_enabled)

    def test_bonjour_restarts_and_stops_when_network_lost(self):
        current = ("10.1.2.3", "en0")
        beacon = Mock()
        beacon.poll.return_value = None
        with patch("plan_a.changes", return_value=nullcontext(lambda: True)), \
                patch("plan_a.current_network", side_effect=[current, current, None]), \
                patch("plan_a.time.monotonic", side_effect=[5, 11, 17]), \
                patch("plan_a.advertise", side_effect=[Mock(), beacon]) as announce:
            plan_a.listen(Mock(), current, "a"*64)
        self.assertEqual(announce.call_count, 2)
        beacon.terminate.assert_called_once()
        beacon.wait.assert_called_once()

    def test_darwin_notifications_and_cleanup(self):
        lib = Mock()
        def register(key, ptr):
            self.assertEqual(key, b"com.apple.system.config.network_change")
            ptr._obj.value = 48
            return 0
        def read(token, ptr):
            self.assertEqual(token.value, 48)
            ptr._obj.value = next(events)
            return 0
        events = iter([1, 0, 1])
        lib.notify_register_check.side_effect = register
        lib.notify_check.side_effect = read
        with patch("plan_a.ctypes.CDLL", return_value=lib):
            with plan_a.changes() as changed:
                self.assertFalse(changed())
                self.assertTrue(changed())
            lib.notify_cancel.assert_called_once()
        with patch("plan_a.ctypes.CDLL", side_effect=OSError):
            with plan_a.changes() as changed:
                self.assertIsNone(changed)

    def test_stable_network_avoids_subprocess_polling(self):
        address = ("10.0.1.2", "en0")
        beacon = Mock()
        beacon.poll.return_value = None
        with patch("plan_a.changes", return_value=nullcontext(lambda: False)), \
                patch("plan_a.current_network", side_effect=[address, None]) as probe, \
                patch("plan_a.time.monotonic", side_effect=range(0, 94, 3)), \
                patch("plan_a.advertise", return_value=beacon):
            plan_a.listen(Mock(), address, "a"*64)
        self.assertEqual(probe.call_count, 2)
        beacon.terminate.assert_called_once()

    def test_offline_backoff_and_failed_binding_keep_existing_pair(self):
        launcher.credentials(self.path, "192.168.1.11", 8787)
        before = (self.path / "pair.json").read_bytes()
        with patch("plan_a.changes", return_value=nullcontext(None)), \
                patch("plan_a.current_network", side_effect=[None, None, ("10.0.0.6", "en0"), KeyboardInterrupt]), \
                patch("dayecho.Server", side_effect=OSError), patch("plan_a.time.sleep") as wait:
            with self.assertRaises(KeyboardInterrupt):
                plan_a.serve()
        self.assertEqual([c.args[0] for c in wait.call_args_list], [3, 6, 12])
        self.assertEqual((self.path / "pair.json").read_bytes(), before)

    def test_offline_notification_ends_long_wait_without_repeated_probes(self):
        changed = Mock(side_effect=[False, True])
        with patch("plan_a.changes", return_value=nullcontext(changed)), \
                patch("plan_a.current_network", side_effect=[None, ("10.2.3.4", "en8")]) as probe, \
                patch("plan_a.time.sleep") as wait:
            self.assertIsNone(plan_a.network_or_wait(30))
            self.assertEqual(probe.call_count, 1)
            self.assertEqual(plan_a.network_or_wait(30), ("10.2.3.4", "en8"))
            self.assertEqual(probe.call_count, 2)
        self.assertEqual([c.args[0] for c in wait.call_args_list], [3, 3])

    def test_offline_without_event_preserves_probe_backoff(self):
        with patch("plan_a.changes", return_value=nullcontext(lambda: False)), \
                patch("plan_a.current_network", return_value=None) as probe, \
                patch("plan_a.time.sleep") as wait:
            self.assertIsNone(plan_a.network_or_wait(30))
        probe.assert_called_once()
        self.assertEqual([c.args[0] for c in wait.call_args_list], [3] * 10)

    def test_digest_reconnect_uses_inflight_result(self):
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="0",
                          DAYECHO_DAILY_SUMMARIES="1")
        self.start()
        service = self.server.service
        entered, release = threading.Event(), threading.Event()

        def digest(_):
            entered.set()
            if not release.wait(4):
                raise AssertionError("test stalled")
            return "synthetic"

        def send():
            return service.summarize("test", lambda reply: {"journal": reply})

        with patch("engine.codex_digest", side_effect=digest) as cli, \
                concurrent.futures.ThreadPoolExecutor(2) as pool:
            first = pool.submit(send)
            self.assertTrue(entered.wait(2))
            self.server.shutdown()
            self.server.server_close()
            with dayecho.Server("127.0.0.1", 0, service=service) as next_server:
                recheck = Mock(side_effect=json.loads)
                second = pool.submit(next_server.service.summarize, "test", recheck)
                release.set()
                self.assertEqual(first.result(), second.result())
                recheck.assert_called_once_with(engine.compact(first.result()))
            cli.assert_called_once()

    def test_plan_a_checks_pin_token_and_mode(self):
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="0")
        self.start()
        host, port = self.server.server_address
        saved = self.path / "pair.json"
        original = json.loads(saved.read_text())
        original["url"] = f"https://{host}:{port}"
        saved.write_text(json.dumps(original))
        self.assertTrue(plan_a.health(self.path, host, port))
        self.assertEqual(plan_a.service_info(self.path, host, port, budget=True)["digestBudget"]["used"], 0)
        self.server.service.audio_enabled = True
        self.assertIsNone(plan_a.service_info(self.path, host, port, budget=True))
        self.assertFalse(plan_a.health(self.path, host, port))
        self.server.service.audio_enabled = False
        for field in ("token", "pin"):
            saved.write_text(json.dumps({**original, field: "bad"}))
            self.assertFalse(plan_a.health(self.path, host, port))

    def test_optional_budget_failure_does_not_change_health(self):
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="0")
        self.start()
        with patch.object(self.server.service.ledger, "budget", side_effect=dayecho.sqlite3.OperationalError):
            self.assertEqual(self.request("/health", budget=True), (200, plan_a.HEALTH))

    def test_large_upload_rejected_before_continue(self):
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="0")
        self.start()
        with patch("engine.codex_digest", side_effect=AssertionError), patch("engine.api", side_effect=AssertionError):
            self.assertEqual(self.before_body("/v1/digest", 800000, authorized=False), 401)
            self.assertEqual(self.before_body("/v1/transcribe", 12000000), 403)
            self.assertEqual(self.before_body("/v1/digest", 800000, summary="api"), 409)
            self.assertEqual(self.before_body("/v1/digest", 3000001), 413)
            self.assertEqual(self.request("/health", budget=True)[1]["digestBudget"]["used"], 0)

    def test_cache_survives_server_upgrade_but_not_provider_change(self):
        stub = self.long_lesson(4)
        with patch("engine.codex_digest", return_value=stub) as cli, patch("engine.api") as api:
            self.assertEqual(self.request("/v1/digest", self.case, summary="codex")[0], 200)
            self.server.service = dayecho.Service()
            self.assertEqual(self.request("/v1/digest", self.case, summary="codex")[0], 200)
            os.environ.update(DAYECHO_SUMMARY="api", DAYECHO_AUDIO="1", OPENAI_API_KEY="test-only")
            self.server.service = dayecho.Service()
            size = len(engine.compact(self.case).encode())
            self.assertEqual(self.before_body("/v1/digest", size, summary="codex"), 409)
            self.assertEqual(self.request("/v1/digest", self.case, summary="api")[0], 429)
            self.assertEqual(cli.call_count, 4)
            api.assert_not_called()

    def test_plan_a_rejects_public_host(self):
        with patch("launcher.address", return_value="203.0.113.99"), patch("plan_a.control") as control:
            with self.assertRaises(ValueError):
                plan_a.start(self.path)
            control.assert_not_called()

    def test_new_network_ignores_old_address(self):
        os.environ["DAYECHO_HOST"] = "10.12.23.45"
        with patch("launcher.system",side_effect=[b"interface: en4", b"192.168.2.42"]):
            self.assertEqual(launcher.network(), ("192.168.2.42", "en4"))
        for host in ["0.0.0.0", "127.0.0.1", "169.254.23.33", "100.65.2.3", "203.0.113.4"]:
            self.assertFalse(launcher.private_lan(host))

    def test_vpn_uses_active_lan_adapter_before_stale_en0(self):
        links = b"""IPv4 network interface information
           utun4 : flags : 0x5
          bridge1 : flags : 0x5
             en8 : flags : 0x5
             en0 : flags : 0x5
        IPv6 network interface information
             en3 : flags : 0x7"""
        calls = []

        def lookup(tool, *args, **kwargs):
            if tool == "/sbin/route":
                return b"interface: utun4"
            if tool == "/usr/sbin/scutil":
                self.assertEqual(args, ("--nwi",))
                return links
            calls.append(args[-1])
            return {"en0": b"192.168.1.2", "en8": b"10.20.30.40"}[args[-1]]

        with patch("launcher.system", side_effect=lookup):
            self.assertEqual(launcher.network(), ("10.20.30.40", "en8"))
        self.assertEqual(calls, ["en8"])

    def test_lan_selection_excludes_public_duplicate_and_virtual_routes(self):
        links = b"""IPv4 network interface information
              en3 : flags : 0x5
              en3 : flags : 0x5
              en9 : flags : 0x5
            utun0 : flags : 0x5
        IPv6 network interface information
              en2 : flags : 0x7"""
        calls = []

        def lookup(tool, *args, **kwargs):
            if tool == "/sbin/route":
                return b"interface: en3"
            if tool == "/usr/sbin/scutil":
                return links
            calls.append(args[-1])
            return b"203.0.113.1"

        with patch("launcher.system", side_effect=lookup), self.assertRaises(ValueError):
            launcher.network()
        self.assertEqual(calls, ["en3", "en9", "en0", "en1"])

    def test_lan_selection_handles_missing_route_tools(self):
        with patch("launcher.system", side_effect=[OSError(), subprocess.TimeoutExpired("scutil", 3),
                                                    b"169.254.1.1", b"172.16.0.4"]):
            self.assertEqual(launcher.network(), ("172.16.0.4", "en1"))

    def test_launcher_text_only(self):
        os.environ.update(DAYECHO_HOST="127.0.0.1", OPENAI_API_KEY="test-only")
        with patch("sys.argv", ["launcher.py"]), patch("builtins.input", side_effect=["4", "YES"]), \
                patch("builtins.print"), patch("launcher.credentials", return_value=("url", "pin")), \
                patch("launcher.run") as run, \
                patch("launcher.shutil.which", return_value="codex"), patch("launcher.getpass.getpass") as prompt:
            launcher.main()
            run.assert_called_once()
            prompt.assert_not_called()
            self.assertNotIn("OPENAI_API_KEY", os.environ)
            self.assertFalse(dayecho.Service().audio_enabled)

    def test_mac_whisper_requires_its_own_mode_and_confirmation(self):
        os.environ.update(DAYECHO_HOST="127.0.0.1", OPENAI_API_KEY="test-only")
        with patch("sys.argv", ["launcher.py"]), patch("builtins.print"), \
                patch("launcher.credentials", return_value=("url", "pin")), patch("launcher.run") as run, \
                patch("launcher.getpass.getpass") as prompt, patch("launcher.shutil.which", return_value=None):
            with patch("builtins.input", side_effect=["5", "NO"]):
                launcher.main()
            run.assert_not_called()
            with patch("builtins.input", side_effect=["5", "YES"]):
                launcher.main()
            run.assert_called_once()
            prompt.assert_not_called()
        self.assertNotIn("OPENAI_API_KEY", os.environ)
        self.assertEqual(os.environ["DAYECHO_AUDIO"], "whisper")
        os.environ["DAYECHO_SUMMARY"] = "api"
        with self.assertRaises(ValueError):
            dayecho.Service()

    def test_mac_whisper_does_not_enable_the_cloud_route(self):
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="whisper")
        with patch("local_whisper.LocalWhisper") as local, patch("engine.api") as api, \
                patch("engine.codex_digest") as codex:
            self.start()
            result = [{"milliseconds": 0, "text": "本机摘录"}]
            transcribe = local.return_value.transcribe
            transcribe.return_value = result
            self.assertEqual(self.request("/health"), (200, {"mode": "live", "summary": "codex",
                                                              "audioEnabled": False, "localWhisper": "small-v1"}))
            url = "/v1/mac-transcribe"
            headers = {"X-DayEcho-Whisper": "small-v1", "X-Clip-ID": self.uid}
            self.assertEqual(self.before_body("/v1/transcribe", 1_000), 403)
            self.assertEqual(self.before_body(url, 1_000, summary=None), 403)
            self.assertEqual(self.before_body(url, 1_000, extra=headers), 403)
            self.assertEqual(self.before_body(url, 24_000_001, summary=None, extra=headers), 413)
            self.assertEqual(self.before_body(url, 15, summary=None, extra={**headers, "X-Clip-ID": "bad"}), 400)
            self.assertEqual(self.request(url, b"test", authorize=False, extra=headers)[0], 401)
            self.assertEqual(self.request(url, {}, extra=headers)[0], 415)
            self.assertEqual(self.request(url, b"test", extra={"X-DayEcho-Whisper": "v2"})[0], 403)
            transcribe.assert_not_called()
            self.assertEqual(self.request(url, b"test", extra=headers), (200, {"id": self.uid, "segments": result}))
            transcribe.assert_called_once_with(b"test")
            api.assert_not_called()
            codex.assert_not_called()
            self.assertEqual(self.server.service.ledger.budget(24)["used"], 0)

    def test_mode_change_refuses_local_whisper_before_reading_audio(self):
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="0")
        self.start()
        headers = {"X-DayEcho-Whisper": "small-v1", "X-Clip-ID": self.uid}
        with patch("engine.api") as api:
            for route in ("text", "paid", "demo"):
                if route == "paid":
                    self.live()
                    os.environ["DAYECHO_AUDIO"] = "1"
                elif route == "demo":
                    os.environ["DAYECHO_MODE"] = "mock"
                self.server.service = dayecho.Service()
                self.assertNotIn("localWhisper", self.request("/health")[1])
                self.assertEqual(self.before_body("/v1/mac-transcribe", 1_000, summary=None, extra=headers), 403)
                self.assertEqual(self.before_body("/v1/transcribe", 1_000, summary=None, extra=headers), 409)
            api.assert_not_called()

    def test_local_audio_and_duplicate_requests(self):
        self.live()
        self.start()
        self.assertTrue(self.request("/health")[1]["audioEnabled"])
        with wave.open(str(self.path / "quiet.wav"), "wb") as wav:
            wav.setparams((1, 2, 16000, 0, "NONE", ""))
            wav.writeframes(bytes(32000))
        m4a = self.path / "clip.m4a"
        subprocess.run(["/usr/bin/afconvert", "-f", "m4af", "-d", "aac",
                        str(self.path / "quiet.wav"), str(m4a)], check=True)
        audio = m4a.read_bytes()
        self.assertEqual(engine.audio_seconds(audio), 1)
        with patch("engine.api", return_value={"text": "测试"}) as upstream:
            self.assertEqual(self.request("/v1/transcribe", b"invalid")[0], 422)
            with concurrent.futures.ThreadPoolExecutor(2) as pool:
                results = list(pool.map(lambda _: self.request("/v1/transcribe", audio), range(2)))
            self.assertEqual(results, [(200, {"text": "测试"})] * 2)
            self.assertEqual(dayecho.Service().transcribe(self.uid, audio)["text"], "测试")
            upstream.assert_called_once()
            self.assertEqual(upstream.call_args.args[0], "audio/transcriptions")
            self.assertIn(b'\r\n\r\ngpt-transcribe\r\n', upstream.call_args.args[1])
            self.assertIn(audio, upstream.call_args.args[1])
            with patch("engine.audio_seconds", return_value=1):
                self.assertEqual(self.request("/v1/transcribe", b"mismatch")[0], 409)

    def test_silent_transcript_is_actionable_and_never_resubmitted_while_cached(self):
        self.live()
        for hours in ("0", "24"):
            with self.subTest(hours=hours), patch("engine.audio_seconds", return_value=30), \
                    patch("engine.api", return_value={"text": " \n "}) as upstream:
                os.environ.update(DAYECHO_STATE=str(self.path / hours), DAYECHO_CACHE_HOURS=hours,
                                  DAYECHO_DAILY_MINUTES="1")
                service = dayecho.Service()
                for _ in range(2):
                    with self.assertRaises(engine.Problem) as silent:
                        service.transcribe(self.uid, b"silent")
                    self.assertEqual(silent.exception.status, 422)
                    self.assertIn("iPhone", str(silent.exception))
                    if hours == "24":
                        service = dayecho.Service()  # Reopen the disk cache.
                upstream.assert_called_once()
                upstream.return_value = {"text": "第二条"}
                self.assertEqual(service.transcribe(str(uuid.uuid4()), b"next"), {"text": "第二条"})
                self.assertEqual(upstream.call_count, 2)

    def test_duration_and_daily_guard(self):
        self.live()
        os.environ["DAYECHO_DAILY_MINUTES"] = "1"
        service = dayecho.Service()
        with patch("engine.subprocess.check_output",
                   return_value="Num Tracks: 1\nHz, aac\nestimated duration: 901.0 sec"):
            with self.assertRaises(engine.Problem):
                engine.audio_seconds(b"    ftyp")
        with patch("engine.audio_seconds", return_value=45), patch("engine.api", return_value={"text": "示例"}) as api:
            service.transcribe(self.uid, b"first")
            with self.assertRaises(engine.Problem) as failure:
                service.transcribe(str(uuid.uuid4()), b"second")
            self.assertEqual(failure.exception.status, 429)
            api.assert_called_once()

    def test_chunked_summary_source_validation(self):
        self.case["clips"][0]["text"] = "多" * 90000
        stub = engine.digest(self.case, "mock", None)
        calls = []

        def generate(material, validate):
            calls.append(json.loads(material))
            return validate(engine.compact(stub))

        result = engine.digest(self.case, "api", generate)
        self.assertGreaterEqual(len(calls), 4)
        self.assertIn("summaries", calls[-1])
        self.assertEqual(result, stub)
        stub["notes"][0]["sourceIDs"] = ["unknown"]
        with self.assertRaises(engine.Problem):
            engine.digest(self.case, "api", generate)

    def long_lesson(self, calls, *, cache="24"):
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="0",
                          DAYECHO_DAILY_SUMMARIES=str(calls), DAYECHO_CACHE_HOURS=cache)
        self.start()
        self.case["clips"][0]["text"] = "甲" * 40000 + "乙" * 40000 + "丙" * 10000
        return engine.compact(engine.digest(self.case, "mock", None))

    def test_budget_rejects_before_first_group(self):
        stub = self.long_lesson(3)
        with patch("engine.codex_digest", return_value=stub) as cli:
            status, payload = self.request("/v1/digest", self.case, summary="codex")
            self.assertEqual(status, 429)
            self.assertIs(payload.get("submitted"), False)
            self.assertEqual(cli.call_count, 0)
            self.assertIn("4 次", payload["error"])
            self.assertIn("3 次", payload["error"])
            self.assertEqual(self.request("/health", budget=True)[1]["digestBudget"]["used"], 0)

    def test_zero_budget_with_receipt_then_provider_limit(self):
        self.live()
        os.environ["DAYECHO_DAILY_SUMMARIES"] = "0"
        self.start()
        headers = {"X-DayEcho-Result-ID": str(uuid.uuid4())}
        with patch("engine.codex_digest", side_effect=engine.Problem(429, "upstream")) as cli:
            status, payload = self.request("/v1/digest", self.case, summary="codex", extra=headers)
            self.assertEqual(status, 429)
            self.assertIs(payload.get("submitted"), False)
            cli.assert_not_called()
            self.server.service.calls = 1
            status, payload = self.request("/v1/digest", self.case, summary="codex", extra=headers)
            self.assertEqual(status, 429)
            self.assertNotIn("submitted", payload)
            cli.assert_called_once()

    def test_budget_concurrent_replay_and_exhausted_cache(self):
        stub = self.long_lesson(4)
        with patch("engine.codex_digest", return_value=stub) as cli, \
                concurrent.futures.ThreadPoolExecutor(3) as pool:
            jobs = [pool.submit(self.request, "/v1/digest", self.case) for _ in range(3)]
            for reply in jobs:
                self.assertEqual(reply.result(), (200, json.loads(stub)))
            self.assertEqual(self.request("/v1/digest", self.case)[0], 200)
            self.case["clips"][0]["time"] = "17:50"
            self.assertEqual(self.request("/v1/digest", self.case)[0], 429)
            self.assertEqual(cli.call_count, 4)

    def test_budget_counts_unique_material_in_memory(self):
        stub = self.long_lesson(3, cache="0")
        self.case["clips"][0]["text"] = "同" * 90000
        with patch("engine.codex_digest", return_value=stub) as cli:
            for _ in range(2):
                self.assertEqual(self.request("/v1/digest", self.case)[0], 200)
            self.assertEqual(cli.call_count, 3)
            self.assertNotIn(stub.encode(), self.server.service.ledger.db.read_bytes())

    def test_budget_charges_failures_and_resumes_only_missing_groups(self):
        stub = self.long_lesson(5)
        with patch("engine.codex_digest", side_effect=[stub, "{}", stub, stub, stub]) as cli:
            self.assertEqual(self.request("/v1/digest", self.case)[0], 502)
            self.assertEqual(self.request("/health", budget=True)[1]["digestBudget"]["used"], 2)
            self.assertEqual(self.request("/v1/digest", self.case)[0], 200)
            self.assertEqual(cli.call_count, 5)
            self.assertEqual(cli.call_args_list[1], cli.call_args_list[2])
            self.assertNotEqual(cli.call_args_list[0], cli.call_args_list[2])

    def test_budget_rechecks_retry_after_failed_merge(self):
        stub = self.long_lesson(4)
        with patch("engine.codex_digest", side_effect=[stub] * 3 + ["{}"]) as cli:
            self.assertEqual(self.request("/v1/digest", self.case)[0], 502)
            status, payload = self.request("/v1/digest", self.case)
            self.assertEqual(status, 429)
            self.assertNotIn("submitted", payload)
            self.assertEqual(cli.call_count, 4)

    def test_health_budget_opt_in_and_rollover(self):
        stub = self.long_lesson(4)
        self.assertEqual(self.request("/health", budget=True, authorize=False)[0], 401)
        self.assertNotIn("digestBudget", self.request("/health")[1])
        with patch("engine.codex_digest", return_value=stub):
            self.assertEqual(self.request("/v1/digest", self.case)[0], 200)
        today = dayecho.dt.date.today()
        self.assertEqual(self.request("/health", budget=True)[1]["digestBudget"],
                         {"day": today.isoformat(), "used": 4, "limit": 4})
        tomorrow = today + dayecho.dt.timedelta(days=1)
        with patch("dayecho.dt.date") as date:
            date.today.return_value = tomorrow
            self.assertEqual(self.request("/health", budget=True)[1]["digestBudget"],
                             {"day": tomorrow.isoformat(), "used": 0, "limit": 4})

    def test_budget_visible_while_summarizing(self):
        stub = self.long_lesson(4)
        entered, release = threading.Event(), threading.Event()

        def generate(_):
            entered.set()
            if not release.wait(4):
                raise AssertionError("health blocked")
            return stub

        with patch("engine.codex_digest", side_effect=generate), \
                concurrent.futures.ThreadPoolExecutor(1) as pool:
            first = pool.submit(self.request, "/v1/digest", self.case)
            try:
                self.assertTrue(entered.wait(2))
                self.assertEqual(self.request("/health", budget=True)[1]["digestBudget"]["used"], 1)
            finally:
                release.set()
            self.assertEqual(first.result()[0], 200)

    def test_no_calls_on_nonshrinking_merge(self):
        stub = self.long_lesson(10)
        raw = json.loads(stub)
        raw["journal"] = "长" * 22500
        with patch("engine.codex_digest", return_value=engine.compact(raw)) as cli:
            self.assertEqual(self.request("/v1/digest", self.case)[0], 422)
            self.assertEqual(cli.call_count, 3)

    def test_cli_isolation(self):
        self.live()
        with patch("engine.subprocess.check_output", side_effect=["Logged in using ChatGPT", '{"notes":[],"tasks":[]}']) as run:
            self.case["clips"][0]["text"] = "隐私文本"
            engine.codex_digest(engine.compact(self.case))
            self.assertIn("隐私文本", run.call_args.kwargs["input"])
            self.assertNotIn(self.uid, run.call_args.kwargs["input"])
            self.assertIn('"id":"S1"', run.call_args.kwargs["input"])
            command = run.call_args.args[0]
            self.assertIn("read-only", command)
            self.assertIn("shell_tool", command)
            self.assertIn("--ignore-user-config", command)
            self.assertIn("--ephemeral", command)
            self.assertNotIn("隐私文本", " ".join(command))
            self.assertNotIn("OPENAI_API_KEY", run.call_args.kwargs["env"])
            self.assertNotIn("DAYECHO_TOKEN", run.call_args.kwargs["env"])

    def test_cli_rejects_unexpected_auth(self):
        with patch("engine.subprocess.check_output", return_value="Logged in with API key") as run:
            with self.assertRaises(engine.Problem):
                engine.codex_digest(engine.compact(self.case))
            run.assert_called_once()

    def test_cache_in_memory(self):
        self.live()
        os.environ["DAYECHO_CACHE_HOURS"] = "0"
        service = dayecho.Service()
        text = "验证正文不落盘"
        with patch("engine.audio_seconds", return_value=30), patch("engine.api", return_value={"text": text}) as api:
            for _ in range(2):
                self.assertEqual(service.transcribe(self.uid, b"test"), {"text": text})
            api.assert_called_once()
        self.assertNotIn(text.encode(), service.ledger.db.read_bytes())

    def test_summary_cache_rechecks_sources_without_rebilling(self):
        self.live()
        good = engine.digest(self.case, "mock", None)
        bad = dict(good, notes=[dict(good["notes"][0], sourceIDs=["unrelated"])])
        for hours in ("0", "24"):
            with self.subTest(hours=hours), patch("engine.codex_digest", return_value=engine.compact(good)) as cli:
                os.environ.update(DAYECHO_CACHE_HOURS=hours, DAYECHO_STATE=str(self.path / hours))
                service = dayecho.Service()
                self.assertEqual(service.digest(self.case), good)
                service.calls = 0
                self.assertEqual(service.digest(self.case), good)
                service.calls = 24
                # Simulate a result accepted by an older validator in the same cache.
                other = dict(self.case, date="2026-12-30")
                with patch("engine.checked", return_value=bad):
                    service.digest(other)
                before = service.ledger.budget(service.calls)
                with self.assertRaises(engine.Problem) as invalid:
                    service.digest(other)
                self.assertEqual(invalid.exception.status, 502)
                self.assertEqual(service.ledger.budget(service.calls), before)
                self.assertEqual(cli.call_count, 2)

    def test_invalid_legacy_cache_does_not_fall_through_to_new_paid_groups(self):
        self.live()
        data = dict(self.case, clips=[{"id": str(uuid.uuid4()), "time": "12:00", "text": "甲" * 90}
                                     for _ in range(300)])
        first = dayecho.Service()
        bad = engine.digest(self.case, "mock", None)  # Source does not occur in any group.
        with patch("engine.codex_digest", return_value="{}") as cli:
            with patch("engine.checked", return_value=bad):
                engine.digest(data, "codex", first.summarize, first.check_layer,
                              item_size=lambda item, _: len(engine.compact(item)))
            self.assertEqual(cli.call_count, 3)
            service = dayecho.Service()
            before = service.ledger.budget(service.calls)
            with self.assertRaises(engine.Problem) as invalid:
                service.digest(data)
            self.assertEqual(invalid.exception.status, 502)
            self.assertEqual(service.ledger.budget(service.calls), before)
            self.assertEqual(cli.call_count, 3)

    def test_broken_digest_not_cached(self):
        self.live()
        self.start()
        expected = engine.digest(self.case, "mock", None)
        with patch("engine.codex_digest", side_effect=["{}", engine.compact(expected)]) as cli:
            self.assertEqual(self.request("/v1/digest", self.case)[0], 502)
            self.assertEqual(self.request("/v1/digest", self.case), (200, expected))
            self.assertEqual(cli.call_count, 2)

    def test_provider_changed_between_health_and_summary(self):
        self.live()
        self.start()
        with patch("engine.api") as api, patch("engine.codex_digest") as cli:
            provider = self.request("/health")[1]["summary"]
            self.assertEqual(provider, "codex")
            self.assertEqual(self.request("/v1/digest", self.case, summary="api")[0], 409)
            self.server.service.summary = "api"
            for expected in (provider, None, "", "unknown"):
                self.assertEqual(self.request("/v1/digest", self.case, summary=expected)[0], 409)
            api.assert_not_called()
            cli.assert_not_called()

    def test_responses_and_retry(self):
        self.live()
        os.environ["DAYECHO_SUMMARY"] = "api"
        self.start()
        stub = engine.digest(self.case, "mock", None)
        response = {"status": "completed", "output": [{"type": "message", "content": [
            {"type": "output_text", "text": engine.compact(stub).replace(self.uid, "S1")}]}]}
        with patch("engine.api", return_value=response) as api:
            self.assertEqual(self.request("/v1/digest", self.case, summary="api"), (200, stub))
            self.assertEqual(self.request("/v1/digest", self.case, summary="api"), (200, stub))
            api.assert_called_once()
            payload = json.loads(api.call_args.args[1])
            self.assertFalse(payload["store"])
            self.assertNotIn(self.uid, payload["input"])
            self.assertEqual(json.loads(payload["input"])["clips"][0]["id"], "S1")
            self.assertTrue(payload["text"]["format"]["strict"])

    def test_short_labels_only_change_references(self):
        other = str(uuid.uuid4()).upper()
        text = "原话有 S2，不能替换它。"
        clip = self.case["clips"][0]
        packet = {"clips": [clip, dict(clip, id=other, text=text), clip]}
        short, restore = engine.model_material(engine.compact(packet))
        sent = json.loads(short)["clips"]
        self.assertEqual([c["id"] for c in sent], ["S1", "S2", "S1"])
        self.assertEqual(sent[1]["text"], text)
        self.assertNotIn(other, short)
        self.assertNotIn(self.uid, short)
        proposal = {"journal": text, "notes": [{"title": text, "body": text, "sourceIDs": ["S2", "S1"]}],
                    "tasks": [{"title": "核对", "due": None, "sourceIDs": ["S2"]}], "plan": []}
        result = json.loads(restore(engine.compact(proposal)))
        self.assertEqual(result["notes"][0]["sourceIDs"], [other, self.uid])
        self.assertEqual(result["notes"][0]["body"], text)
        self.assertEqual(result["tasks"][0]["sourceIDs"], [other])
        self.assertEqual(result["journal"], text)
        again, read_back = engine.model_material(engine.compact({"summaries": [result]}))
        self.assertNotIn(other, again)
        self.assertNotIn(self.uid, again)
        summary = json.loads(again)["summaries"][0]
        self.assertEqual(summary["notes"][0]["sourceIDs"], ["S1", "S2"])
        self.assertEqual(json.loads(read_back(engine.compact(summary))), result)
        self.assertLessEqual(len(engine.compact(summary)), engine.model_size(result, "summaries"))

    def test_wrong_group_and_non_list_labels_are_rejected(self):
        _, restore = engine.model_material(engine.compact(self.case))
        for bad in (["S2"], ["s1"], [self.uid], "S1", [None], [["S1"]]):
            with self.assertRaises((TypeError, ValueError, KeyError)):
                restore(engine.compact({"notes": [], "tasks": [{"sourceIDs": bad}]}))

    def test_reference_table_is_scoped_to_one_call_and_works_at_limit(self):
        original = self.case["clips"][0]
        for batch in (0, 1):
            clips = [dict(original, id=f"sample_{batch}_{i}") for i in range(5000)]
            material, restore = engine.model_material(engine.compact({"clips": clips}))
            sent = json.loads(material)["clips"]
            self.assertEqual(sent[-1]["id"], "S5000")
            self.assertEqual(len(set(c["id"] for c in sent)), 5000)
            self.assertEqual(len(engine.compact(sent[-1])), engine.model_size(clips[-1], "clips"))
            body = restore(engine.compact({"notes": [], "tasks": [{"sourceIDs": ["S1", "S5000"]}]}))
            self.assertEqual(json.loads(body)["tasks"][0]["sourceIDs"], [clips[0]["id"], clips[-1]["id"]])

    def test_cached_long_journal_survives_changed_model_batch_size(self):
        self.live()
        first = dayecho.Service()
        data = {"date": self.case["date"], "clips": [
            {"id": str(uuid.uuid4()), "time": "12:00", "text": "甲" * 90} for _ in range(300)]}

        def previous(material):
            batch = json.loads(material)
            if "clips" in batch:
                uid = batch["clips"][0]["id"]
            else:
                uid = batch["summaries"][0]["notes"][0]["sourceIDs"][0]
            return engine.compact({"journal": "观测", "tasks": [], "plan": [],
                                   "notes": [{"title": "课", "body": "星图", "sourceIDs": [uid]}]})

        with patch("engine.codex_digest", side_effect=previous) as cli:
            prior = engine.digest(data, "codex", first.summarize, first.check_layer,
                                  item_size=lambda item, _: len(engine.compact(item)))
            self.assertEqual(cli.call_count, 3)
            service = dayecho.Service()
            service.calls = 0
            self.assertEqual(service.digest(data), prior)
            data["clips"][-1]["text"] = "订正"
            with self.assertRaises(engine.Problem) as refused:
                service.digest(data)
            self.assertEqual(refused.exception.status, 429)
            self.assertEqual(cli.call_count, 3)
            service.calls = 4
            self.assertEqual(service.digest(data), prior)
            self.assertEqual(cli.call_count, 4)
            self.assertEqual(service.digest(data), prior)
            self.assertEqual(cli.call_count, 4)

    def test_provider_references_restore_across_chunks_and_codex_merge(self):
        self.live()
        service = dayecho.Service()
        clips = [dict(self.case["clips"][0], id=str(uuid.uuid4()), text="月" * 220) for _ in range(300)]
        seen = []

        def invoke(cmd, **kwargs):
            if cmd == ["codex", "login", "status"]:
                return "Logged in using ChatGPT"
            material = kwargs["input"].split("\n材料 JSON\n", 1)[1]
            self.assertFalse(any(c["id"] in material for c in clips))
            packet = json.loads(material)
            seen.append(packet)
            if "clips" in packet:
                labels = [c["id"] for c in packet["clips"]]
            else:
                labels = [key for d in packet["summaries"] for key in d["notes"][0]["sourceIDs"]]
            return engine.compact({"journal": "归纳", "notes": [{"title": "月相", "body": "观测",
                                   "sourceIDs": [labels[0], labels[-1]]}], "tasks": [], "plan": []})

        data = {"date": self.case["date"], "clips": clips}
        with patch("engine.subprocess.check_output", side_effect=invoke):
            result = service.digest(data)
            self.assertEqual(result["notes"][0]["sourceIDs"], [clips[0]["id"], clips[-1]["id"]])
            self.assertIn("summaries", seen[-1])
            self.assertEqual(len(seen), 3)
            self.assertEqual(service.digest(data), result)
            self.assertEqual(len(seen), 3)

    def test_invalid_due_date_keeps_text_but_does_not_relax_source_checks(self):
        result = engine.digest(self.case, "mock", None)
        task = result["tasks"][0]
        for due in (None, "", "2027-02-29 16:00", "2027-02-28 24:00", "明早", 0, "2028-02-29 09:00"):
            task["due"] = due
            checked = engine.checked(result, {self.uid}, "2027-01-01")
            self.assertEqual(checked["tasks"][0]["due"], due if due == "2028-02-29 09:00" else None)
            self.assertEqual(checked["tasks"][0]["title"], task["title"])
            self.assertEqual(checked["journal"], result["journal"])
        task.update(due="明早", sourceIDs=["unknown"])
        with self.assertRaises(ValueError):
            engine.checked(result, {self.uid}, "2027-01-01")

    def test_forged_alias_does_not_reach_the_cache(self):
        self.live()
        service = dayecho.Service()
        result = engine.digest(self.case, "mock", None)
        valid = engine.compact(result).replace(self.uid, "S1")
        invalid = valid.replace("S1", "S2")
        with patch("engine.subprocess.check_output",
                   side_effect=["Logged in with ChatGPT", invalid, "Logged in with ChatGPT", valid]) as calls:
            with self.assertRaises(engine.Problem) as failed:
                service.digest(self.case)
            self.assertEqual(failed.exception.status, 502)
            self.assertEqual(service.ledger.budget(5)["used"], 1)
            self.assertEqual(service.digest(self.case), result)
            self.assertEqual(service.digest(self.case), result)
            self.assertEqual(calls.call_count, 4)
            self.assertEqual(service.ledger.budget(5)["used"], 2)

    def test_clipboard_only_allows_expected_private_fields(self):
        launcher.credentials(self.path, "192.168.40.3", 8787)
        saved = self.path / "pair.json"
        pair = json.loads(saved.read_text())
        with patch("sys.argv", ["launcher.py", "pair"]), patch("launcher.system") as system, \
                patch("builtins.print") as output:
            launcher.main()
            self.assertEqual(system.call_args.args, ("/usr/bin/pbcopy",))
            self.assertEqual(json.loads(system.call_args.kwargs["input"]), pair)
            self.assertNotIn(pair["token"], str(output.call_args_list))
            system.reset_mock()
            for bad in [dict(pair, extra="blocked"), dict(pair, url="https://203.0.113.9:8787"),
                        dict(pair, pin="bad"), dict(pair, token="a"*40)]:
                saved.write_text(json.dumps(bad))
                with self.assertRaises(ValueError):
                    launcher.main()
            system.assert_not_called()

    def test_pair_reuse(self):
        options = launcher.credentials(self.path, "127.0.0.1", 8787)
        self.assertEqual(options, launcher.credentials(self.path, "127.0.0.1", 8787))
        file = self.path / "pair.json"
        self.assertEqual(file.stat().st_mode & 0o777, 0o600)
        pair = json.loads(file.read_text())
        self.assertEqual(set(pair), {"url", "pin", "token"})
        self.assertEqual(pair["pin"], options[1])
        self.assertNotIn("OPENAI_API_KEY", pair)


if __name__ == "__main__":
    unittest.main()
