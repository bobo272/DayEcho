"""Run on macOS with python3 -B Verification/check.py. Only the loopback mock is used."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Server"))
import dayecho
import launcher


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


if __name__ == "__main__":
    main()
