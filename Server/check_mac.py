"""Read-only Plan A diagnostics. Never print command output, endpoints or credentials."""
import os
from pathlib import Path
import subprocess
import sys

import launcher
import plan_a


def visible(interface, pin):
    try:
        result = subprocess.run(
            ["/usr/bin/dns-sd", "-i", interface, "-B", "_dayecho._tcp.", "local."],
            env={"PATH": "/usr/bin:/bin"}, capture_output=True, timeout=3)
        output = result.stdout
    except subprocess.TimeoutExpired as exc:
        output = exc.stdout or b""
    except OSError:
        return False
    name = ("DayEcho-" + pin[:16]).encode()
    return any(line.split()[-1:] == [name] and b"Add" in line.split() for line in output.splitlines())


def check(folder):
    print("拾声 · Mac 方案 A 自检")
    print("不上传录音或文字，不调用模型，不修改配置。\n")
    running = plan_a.control("print", f"{plan_a.DOMAIN}/{plan_a.LABEL}")
    print("✓ 登录服务已加载" if running else "× 未找到登录服务。请运行 PlanA.command。")
    network = plan_a.current_network()
    if not network:
        print("× 未找到可用的局域网地址。请将 Mac 和 iPhone 接入同一可信网络。")
        return False
    host, interface = network
    print("✓ 已连接私有局域网")
    if not running:
        return False
    try:
        if folder.is_symlink() or folder.stat().st_mode & 0o077:
            raise ValueError
        pair = launcher.read_pair(folder)
    except (OSError, ValueError):
        print("× 配对文件缺失或不可用。请检查服务文件权限并重新运行 PlanA.command。")
        return False
    if pair["url"] != f"https://{host}:{plan_a.PORT}":
        print("× 服务地址还未更新。刚换网时请稍候重试，再打开最新配对码。")
        return False
    status = plan_a.service_info(folder, host, budget=True)
    if status is None:
        print("× 无法验证仅文字服务。请检查 8787 端口是否被占用，并重新运行 PlanA.command。")
        return False
    print("✓ HTTPS、证书指纹和配对授权正常，服务仅接收文字")
    budget = status.get("digestBudget")
    if isinstance(budget, dict):
        used, limit = budget.get("used"), budget.get("limit")
        if all(type(n) is int and 0 <= n <= 100 for n in (used, limit)):
            print(f"✓ 今日已登记 {used} 次，Mac 每日上限 {limit} 次，还可调用 {max(0, limit - used)} 次。")
    if visible(interface, pair["pin"]):
        print("✓ 本机可发现拾声的 Bonjour 广播")
    else:
        print("• 本机暂未发现 Bonjour 广播。可重新扫码或粘贴最新配对信息直连。")
    try:
        signed_in = plan_a.codex_signed_in()
    except (OSError, subprocess.SubprocessError):
        signed_in = False
    if not signed_in:
        print("× 无法确认 Codex 订阅登录。请检查 Codex CLI 并通过 ChatGPT 登录。")
        return False
    print("✓ Codex CLI 已通过 ChatGPT 登录。未查询剩余额度。")
    print("\n若手机仍连不上，请允许拾声访问本地网络，检查 Mac 防火墙提示，并避开隔离设备的访客 Wi-Fi。")
    print("本机检查无法确认 iPhone 的权限、网络互访或相机扫码结果。")
    return True


if __name__ == "__main__":
    folder = Path(os.environ.get("DAYECHO_STATE", Path.home() / "Library/Application Support/DayEcho"))
    try:
        passed = check(folder)
    except (OSError, ValueError, subprocess.SubprocessError):
        print("自检中断。请确认 Mac 已登录、联网并启动方案 A。")
        passed = False
    if sys.stdin.isatty():
        try:
            input("\n按回车关闭　")
        except EOFError:
            pass
    sys.exit(0 if passed else 1)
