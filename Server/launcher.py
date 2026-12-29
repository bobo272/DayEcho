"""macOS 启动助手。只有用户主动运行 pair 才写入配对剪贴板。"""

import getpass
import ipaddress
import json
import os
import re
import secrets
import shutil
import ssl
import subprocess
import sys
import tempfile
from pathlib import Path

from dayecho import compact, run, sha, state_dir


def system(*cmd, **opts):
    return subprocess.check_output(cmd, stderr=subprocess.DEVNULL,
                                   env={"PATH": "/usr/bin:/bin:/usr/sbin:/sbin"}, **opts)


def private_lan(host):
    ip = ipaddress.IPv4Address(host)
    return any(ip in ipaddress.ip_network(net) for net in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))


def lan_interfaces():
    # Check the default interface first. With a VPN it can be a tunnel,
    # so also try active IPv4 adapters in System Configuration order.
    try:
        route = system("/sbin/route", "-n", "get", "default", timeout=3)
        m = re.search(rb"(?m)^\s*interface:\s*(en[0-9]+)\s*$", route)
        if m:
            yield m[1].decode("ascii")
    except (OSError, subprocess.SubprocessError):
        pass
    try:
        links = system("/usr/sbin/scutil", "--nwi", timeout=3)
        ipv4 = links.split(b"IPv6 network interface information", 1)[0]
        for name in re.findall(rb"(?m)^\s*(en[0-9]+)\s*:\s*flags\b", ipv4):
            yield name.decode("ascii")
    except (OSError, subprocess.SubprocessError):
        pass
    yield from ("en0", "en1")


def network():
    # Never inherit the previous address that credentials() exports to the server.
    checked = set()
    for interface in lan_interfaces():
        if interface in checked:
            continue
        checked.add(interface)
        try:
            ip = ipaddress.IPv4Address(system("/usr/sbin/ipconfig", "getifaddr", interface, timeout=3).decode().strip())
            if private_lan(ip):
                return str(ip), interface
        except (OSError, ValueError, subprocess.SubprocessError):
            pass
    raise ValueError("未找到可用局域网 IPv4 地址。请连接个人 Wi-Fi 或手动指定 DAYECHO_HOST。")


def address():
    if os.getenv("DAYECHO_HOST"):
        host = str(ipaddress.IPv4Address(os.environ["DAYECHO_HOST"]))
        if host != "127.0.0.1" and not private_lan(host):
            raise ValueError("仅支持私有局域网 IPv4 地址。")
        return host
    return network()[0]


def write_private(path, data):
    # Never expose a partial pairing token during network transitions.
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        try:
            tmp.write(data)
            tmp.close()
            os.replace(tmp.name, path)
        finally:
            Path(tmp.name).unlink(missing_ok=True)


def publish_pair(folder, url, pin):
    path = folder / "pair.json"
    value = compact({"url": url, "token": os.environ["DAYECHO_TOKEN"], "pin": pin}).encode()
    if not path.exists() or path.read_bytes() != value:
        write_private(path, value)
    path.chmod(0o600)


def credentials(folder, host, port, *, publish=True):
    key, cert, saved = folder / "server.key", folder / "server.pem", folder / "pair.json"
    previous = json.loads(saved.read_text()) if saved.exists() else {}
    url = f"https://{host}:{port}"
    valid = key.exists() and cert.exists()
    if valid:
        try:
            system("/usr/bin/openssl", "x509", "-in", str(cert), "-noout", "-checkend", "86400")
        except subprocess.CalledProcessError:
            valid = False
    if not valid:
        system("/usr/bin/openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes",
               "-sha256", "-days", "180", "-subj", "/CN=DayEcho", "-addext", f"subjectAltName=IP:{host}",
               "-addext", "basicConstraints=critical,CA:FALSE", "-addext", "extendedKeyUsage=serverAuth",
               "-keyout", str(key), "-out", str(cert))
    pin = sha(ssl.PEM_cert_to_DER_cert(cert.read_text()))
    token = previous["token"] if previous.get("pin") == pin else secrets.token_urlsafe(32)
    for path in (key, cert):
        path.chmod(0o600)
    os.environ.update(DAYECHO_TOKEN=token, DAYECHO_CERT=str(cert), DAYECHO_KEY=str(key),
                      DAYECHO_HOST=host, DAYECHO_PORT=str(port))
    if publish:
        publish_pair(folder, url, pin)
    return url, pin


def read_pair(folder):
    saved = folder / "pair.json"
    if not saved.is_file() or saved.is_symlink():
        raise ValueError("请先启动拾声 Mac 服务。")
    attrs = saved.stat()
    if attrs.st_mode & 0o077 or attrs.st_uid != os.getuid() or attrs.st_size > 1024:
        raise ValueError("配对文件权限或大小异常，请检查 Mac 服务。")
    pairing = json.loads(saved.read_text())
    if not isinstance(pairing, dict) or set(pairing) != {"url", "pin", "token"} or not all(
            isinstance(value, str) for value in pairing.values()):
        raise ValueError("配对文件格式不正确，请检查服务状态。")
    endpoint = re.fullmatch(r"https://([0-9.]+):([0-9]{1,5})", pairing["url"])
    if (not endpoint or not private_lan(endpoint[1]) or not 1 <= int(endpoint[2]) <= 65535
            or not re.fullmatch(r"[0-9a-f]{64}", pairing["pin"])
            or not re.fullmatch(r"[A-Za-z0-9_-]{32,128}", pairing["token"])
            or len(set(pairing["token"])) < 10):
        raise ValueError("配对信息无效，请重新运行 Mac 服务。")
    return pairing


def main():
    os.umask(0o077)
    folder = state_dir()
    if sys.argv[1:] == ["pair"]:
        pairing = read_pair(folder)
        print("请与手机核对地址", pairing["url"], "\n证书 SHA-256", pairing["pin"])
        system("/usr/bin/pbcopy", input=compact(pairing).encode())
        print("已复制含密钥的配对信息。请仅在自己的拾声 App 内粘贴，完成后复制其他内容覆盖剪贴板。")
        return
    print("拾声 · 仅供个人可信局域网。\n1 演示（不外发，不计费）\n"
          "2 OpenAI 文件转写 + Codex 订阅总结\n3 OpenAI 文件转写 + API 文字总结\n"
          "4 iPhone 本机转写 + Codex 订阅总结（只收文字，无需 API Key）\n"
          "5 Mac 本机 Whisper 单段转写 + 可选 Codex 文字总结（无需 API Key）")
    selection = input("输入 1 / 2 / 3 / 4 / 5，默认 1　").strip() or "1"
    if selection not in ("1", "2", "3", "4", "5"):
        raise ValueError("选项无效。")
    if selection in ("2", "4") and not shutil.which("codex"):
        raise ValueError("未找到 Codex CLI。请在已安装并登录 ChatGPT 的终端内运行启动器。")
    if selection == "1":
        os.environ["DAYECHO_MODE"] = "mock"
    elif selection in ("4", "5"):
        if selection == "5":
            print("Mac 允许接收单段录音，使用已安装的 Whisper small 转写，临时文件在处理结束后清理。")
            print("云端音频转写关闭。文字总结及问答会通过 Codex 提交给 OpenAI，请先核对手机原有授权。")
            if not shutil.which("codex"):
                print("未找到 Codex CLI，仍可使用 Whisper 转写。")
        else:
            print("Mac 拒收音频。文字将通过 Codex 提交给 OpenAI，使用已登录账户的订阅额度。")
        if input("已获许可并同意本次模式，请输入 YES　") != "YES":
            return
        os.environ.pop("OPENAI_API_KEY", None)
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex",
                          DAYECHO_AUDIO="whisper" if selection == "5" else "0")
    else:
        print("录音文件及摘要材料将提交至 OpenAI。项目 Key 所属组织先使用可用赠额，"
              "用完后可能继续使用付费余额。请确认已取得录音和上传许可。")
        print("每日预算", os.environ.get("DAYECHO_DAILY_MINUTES", "360"), "分钟转写及",
              os.environ.get("DAYECHO_DAILY_SUMMARIES", "24"), "次摘要模型调用。")
        if input("同意上传及可能发生的费用，请输入 YES　") != "YES":
            return
        if not os.environ.get("OPENAI_API_KEY"):
            if not sys.stdin.isatty():
                raise ValueError("请在终端中输入密钥。")
            os.environ["OPENAI_API_KEY"] = getpass.getpass("项目 API Key（隐藏输入，仅本次运行有效）　").strip()
        os.environ.update(DAYECHO_MODE="live", DAYECHO_SUMMARY="codex" if selection == "2" else "api",
                          DAYECHO_AUDIO="1")
    url, pin = credentials(folder, address(), int(os.environ.get("DAYECHO_PORT", "8787")))
    print("地址", url, "\n证书 SHA-256", pin, "\n请双击 Pair.command 复制配对信息。此窗口保持开启，按 Ctrl+C 停止。")
    run()


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, EOFError):
        pass
    except ValueError as exc:
        raise SystemExit(str(exc))
    except (OSError, subprocess.SubprocessError):
        raise SystemExit("无法启动或配对。请检查证书、目录权限或端口占用。")
