"""Personal, text-only DayEcho agent with local Bonjour discovery."""
from contextlib import closing, contextmanager
import ctypes
import http.client
import json
import os
from pathlib import Path
import plistlib
import socket
import ssl
import subprocess
import sys
import time

import dayecho
import launcher

LABEL = "local.dayecho.text"
DOMAIN = f"gui/{os.getuid()}"
CONFIG = Path.home() / "Library/LaunchAgents" / (LABEL + ".plist")
PORT = 8787
HEALTH = {"mode": "live", "summary": "codex", "audioEnabled": False}
FILES = ("dayecho.py", "engine.py", "launcher.py", "plan_a.py")


def control(*args):
    return subprocess.run(["/bin/launchctl", *args], capture_output=True, timeout=25).returncode == 0


def job(folder, host=None):
    # No IP, credential or command-line token is stored in the login item.
    return {"Label": LABEL, "RunAtLoad": True, "KeepAlive": True, "ThrottleInterval": 15,
            "Umask": 0o077, "WorkingDirectory": str(folder),
            "ProgramArguments": [
                "/usr/bin/env", "-i", f"HOME={Path.home()}", "LANG=en_US.UTF-8",
                "PATH=" + os.environ["PATH"], "DAYECHO_STATE=" + str(folder),
                "/usr/bin/python3", "-B", str(folder / "runtime" / "plan_a.py"), "serve"]}


def advertise(interface, host, pin):
    # Advertise only on the selected LAN. The pin prefix identifies a candidate, not trust.
    return subprocess.Popen(["/usr/bin/dns-sd", "-i", interface, "-R", "DayEcho-" + pin[:16],
                             "_dayecho._tcp.", "local.", str(PORT), "v=1", "addr=" + host],
                            env={"PATH": "/usr/bin:/bin"}, stdin=subprocess.DEVNULL,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def current_network():
    try:
        return launcher.network()
    except (OSError, ValueError, subprocess.SubprocessError):
        return None


@contextmanager
def changes():
    # macOS notify_check reads a shared memory flag. Missing or dropped events are
    # harmless: periodically validate the actual active interface and address too.
    token, changed = ctypes.c_int(), ctypes.c_int()
    try:
        lib = ctypes.CDLL(None)
        register, check, cancel = lib.notify_register_check, lib.notify_check, lib.notify_cancel
        active = register(b"com.apple.system.config.network_change", ctypes.byref(token)) == 0
    except (AttributeError, OSError):
        active = False
    if not active:
        yield None
        return

    def poll():
        return check(token, ctypes.byref(changed)) != 0 or bool(changed.value)

    try:
        poll()  # The first check is always positive.
        yield poll
    finally:
        cancel(token)


def listen(server, network, pin):
    beacon = None
    server.timeout = 3
    try:
        with changes() as changed:
            check_at = fallback = 0
            while True:
                now = time.monotonic()
                if now >= check_at:
                    if (changed and changed()) or now >= fallback:
                        if current_network() != network:
                            return
                        fallback = now + (90 if changed else 15)
                    if beacon is None or beacon.poll() is not None:
                        beacon = advertise(network[1], network[0], pin)
                    check_at = now + 3
                server.handle_request()
                server.service_actions()
    finally:
        if beacon is not None and beacon.poll() is None:
            beacon.terminate()
            try:
                beacon.wait(timeout=3)
            except subprocess.TimeoutExpired:
                beacon.kill()
                beacon.wait()


def network_or_wait(delay):
    # Subscribe before checking so an address change during discovery is not lost.
    # While offline, poll only the notification flag. Keep expensive probes backed off.
    with changes() as changed:
        network = current_network()
        if network:
            return network
        if changed is None:
            time.sleep(delay)
        else:
            for elapsed in range(0, delay, 3):
                time.sleep(min(3, delay - elapsed))
                if changed():
                    break
    return None


def serve():
    os.umask(0o077)
    os.environ.pop("OPENAI_API_KEY", None)
    os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex", DAYECHO_AUDIO="0")
    folder = launcher.state_dir()
    service = None
    delay = 3
    while True:
        network = network_or_wait(delay)
        if not network:
            delay = min(30, delay * 2)
            continue
        host, interface = network
        if not launcher.private_lan(host):
            raise ValueError("服务只接受私有局域网。")
        url, pin = launcher.credentials(folder, host, PORT, publish=False)
        # Use one ledger, lock and request cache even if a request spans a Wi-Fi change.
        if service is None or service.auth != ("Bearer " + os.environ["DAYECHO_TOKEN"]).encode():
            service = dayecho.Service()
        try:
            with dayecho.Server(host, PORT, str(folder / "server.pem"), str(folder / "server.key"),
                                service=service) as server:
                # A busy port must not publish an address owned by another service.
                launcher.publish_pair(folder, url, pin)
                delay = 3
                listen(server, network, pin)
        except OSError:
            time.sleep(delay)
            delay = min(30, delay * 2)


def service_info(folder, host, port=PORT, *, budget=False):
    try:
        pair = json.loads((folder / "pair.json").read_text())
        if pair["url"] != f"https://{host}:{port}":
            return None
        # The self-signed leaf may have the original IP in its SAN. Keep certificate
        # verification enabled and pin its exact DER before sending any authorization.
        tls = ssl.create_default_context(cafile=str(folder / "server.pem"))
        tls.check_hostname = False
        with closing(http.client.HTTPSConnection(host, port, context=tls, timeout=3)) as conn:
            conn.connect()
            if launcher.sha(conn.sock.getpeercert(binary_form=True)) != pair["pin"]:
                return None
            headers = {"Authorization": "Bearer " + pair["token"]}
            if budget:
                headers["X-DayEcho-Budget"] = "1"
            conn.request("GET", "/health", headers=headers)
            reply = conn.getresponse()
            info = json.loads(reply.read(512))
            if reply.status != 200 or not isinstance(info, dict):
                return None
            expected = {k: v for k, v in info.items() if not (budget and k == "digestBudget")}
            return info if expected == HEALTH and info["audioEnabled"] is False else None
    except (OSError, ValueError, KeyError, http.client.HTTPException):
        return None


def health(folder, host, port=PORT):
    return service_info(folder, host, port) is not None


def codex_signed_in():
    auth = subprocess.run(["codex", "login", "status"], capture_output=True, timeout=15,
                          env={k: os.environ[k] for k in ("HOME", "PATH")})
    status = (auth.stdout + auth.stderr).lower()
    return auth.returncode == 0 and b"chatgpt" in status and b"api key" not in status


def start(folder):
    host = launcher.address()
    if not launcher.private_lan(host):
        raise ValueError("请先连接可信的个人局域网。")
    if not codex_signed_in():
        raise ValueError("请在 Mac 上使用 ChatGPT 账户登录 Codex CLI。")
    runtime = folder / "runtime"
    source = Path(__file__).parent
    config = plistlib.dumps(job(folder))
    loaded = control("print", f"{DOMAIN}/{LABEL}")
    healthy = health(folder, host)
    if loaded and healthy and CONFIG.is_file() and CONFIG.read_bytes() == config and all(
            (runtime / f).is_file() and (source / f).read_bytes() == (runtime / f).read_bytes()
            for f in FILES):
        return
    if not (loaded and healthy):
        with socket.socket() as probe:
            probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            probe.bind((host, PORT))
    if loaded and not control("bootout", "--wait", f"{DOMAIN}/{LABEL}"):
        raise ValueError("请先停止旧的方案 A 服务后重试。")
    runtime.mkdir(exist_ok=True, mode=0o700)
    for name in FILES:
        launcher.write_private(runtime / name, (source / name).read_bytes())
    CONFIG.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    launcher.write_private(CONFIG, config)
    if not control("bootstrap", DOMAIN, str(CONFIG)):
        raise ValueError("未能加载方案 A，请从 Mac 登录的桌面打开。")
    for _ in range(48):
        time.sleep(0.25)
        if health(folder, host):
            return
    raise ValueError("服务未通过检查，请确认 Mac 网络和端口，再重新打开。")


def stop():
    label = f"{DOMAIN}/{LABEL}"
    if control("print", label) and not control("bootout", "--wait", label):
        raise ValueError("未能停止方案 A。")
    CONFIG.unlink(missing_ok=True)
    print("方案 A 已停止并取消登录自启。手机本地录音和转写不受影响。")


if __name__ == "__main__":
    os.umask(0o077)
    try:
        if sys.argv[1:] == ["serve"]:
            serve()
        elif sys.argv[1:] == ["stop"]:
            stop()
        else:
            start(launcher.state_dir())
            print("拾声 · 方案 A 已就绪。音频上传已禁用，授权后的文字通过 Codex 订阅处理。")
            print("首次配对请双击 ShowPairing.command，在手机的拾声中扫码。也可使用 Pair.command。")
            print("可关闭窗口。登录后自动启动，在私有局域网通过 Bonjour 重新发现服务。")
            if sys.stdin.isatty() and input("按回车保持运行，输入 S 后回车停止服务　").strip().lower() == "s":
                stop()
    except (OSError, subprocess.SubprocessError):
        raise SystemExit("无法启动，请检查 Codex CLI、局域网、8787 端口和服务权限。")
    except ValueError as exc:
        raise SystemExit(str(exc))
