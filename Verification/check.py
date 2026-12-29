"""Run on macOS with python3 -B Verification/check.py. Only synthetic responses on loopback."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Server"))
import dayecho
import launcher


def check_whisper(client, host, pairing):
    # Real TLS and service routing. The CI machine needs neither audio nor a model.
    with patch.dict(os.environ, DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="whisper"), \
            patch("local_whisper.LocalWhisper") as backend, \
            patch.object(dayecho.engine, "codex_digest", side_effect=AssertionError) as provider, \
            patch.object(dayecho.engine, "api", side_effect=AssertionError) as api, \
            dayecho.Server(host, 0, os.environ["DAYECHO_CERT"], os.environ["DAYECHO_KEY"]) as server:
        backend.return_value.transcribe.return_value = [
            {"milliseconds": 0, "text": "課程"}, {"milliseconds": 8100, "text": "星期五交作業。"}]
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            local = dict(pairing, url=f"https://{host}:{server.server_port}")
            result = subprocess.run([client, "--whisper"], input=json.dumps(local).encode(),
                                    env={"PATH": os.environ["PATH"]}, timeout=45)
            if result.returncode:
                raise SystemExit("Mac 本机转写的接口检查失败。")
            backend.return_value.transcribe.assert_called_once_with(b"DAYECHO_WHISPER_SAMPLE")
            provider.assert_not_called()
            api.assert_not_called()
        finally:
            server.shutdown()
            worker.join()


def check_results(client, host, pairing):
    # Exercise the real ledger and transport with synthetic output. No external provider is available.
    def sample(material):
        return dayecho.compact(dayecho.engine.digest(json.loads(material), "mock", None))

    def question(material, rules, schema):
        if json.loads(material) != {"question": "报告什么时候交？", "sources": [
                {"id": "S1", "recorded": "2026-12-31 10:01:05", "text": "周五晚八点交报告。"}]}:
            raise AssertionError("超出用户选择的材料范围")
        return dayecho.compact({"points": [{"sourceID": "S1", "quote": "周五晚八点", "answer": "周五晚上八点。"}]})

    with patch.dict(os.environ, DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="0",
                    DAYECHO_DAILY_SUMMARIES="2"), \
            patch.object(dayecho.engine, "_codex_json", side_effect=question) as qa, \
            patch.object(dayecho.engine, "codex_digest", side_effect=sample) as provider, \
            patch.object(dayecho.engine, "api", side_effect=AssertionError) as api, \
            dayecho.Server(host, 0, os.environ["DAYECHO_CERT"], os.environ["DAYECHO_KEY"]) as server:
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            local = dict(pairing, url=f"https://{host}:{server.server_port}")
            result = subprocess.run([client, "--results"], input=json.dumps(local).encode(),
                                    env={"PATH": os.environ["PATH"]}, timeout=45)
            if result.returncode:
                raise SystemExit("单次问答或按编号取回日志的接口检查失败。")
            qa.assert_called_once()
            provider.assert_called_once()
            api.assert_not_called()
        finally:
            server.shutdown()
            worker.join()


def main():
    # Keep all ephemeral credentials private and out of the project. No API credentials
    # or production state directories are inherited from a developer's environment.
    os.umask(0o077)
    with tempfile.TemporaryDirectory(prefix="DayEcho-") as tmp:
        folder = Path(tmp)
        os.environ.clear()
        os.environ.update(PATH="/usr/bin:/bin:/usr/sbin:/sbin", DAYECHO_STATE=tmp,
                          DAYECHO_MODE="mock", DAYECHO_CACHE_HOURS="0")
        client = folder / "GatewayCheck"
        subprocess.run(["/usr/bin/xcrun", "swiftc", "-swift-version", "5",
                        *sorted((ROOT / "Shared").glob("*.swift")), ROOT / "Phone/Transport.swift",
                        ROOT / "Verification/GatewayCheck.swift", "-o", client], check=True, timeout=180)
        # Port zero asks the kernel to allocate a free port before any request is made.
        host = "127.0.0.1"
        launcher.credentials(folder, host, 0)
        with dayecho.Server(host, 0, os.environ["DAYECHO_CERT"], os.environ["DAYECHO_KEY"]) as server:
            if server.service.mode != "mock" or server.service.audio_enabled:
                raise RuntimeError("服务未处于离线演示模式，已中止。")
            pairing = json.loads((folder / "pair.json").read_text())
            pairing["url"] = f"https://{host}:{server.server_port}"
            worker = threading.Thread(target=server.serve_forever, daemon=True)
            worker.start()
            try:
                print("负向测试将主动拒绝错误证书，预期服务端报告一次握手中断。", flush=True)
                # Deliver the temporary token only on stdin, never via arguments, output or keychain.
                result = subprocess.run([client], input=json.dumps(pairing).encode(),
                                        env={"PATH": os.environ["PATH"]}, timeout=45)
                if result.returncode:
                    raise SystemExit("跨端接口检查失败。")
            finally:
                server.shutdown()
                worker.join()
        check_results(client, host, pairing)
        check_whisper(client, host, pairing)


if __name__ == "__main__":
    main()
