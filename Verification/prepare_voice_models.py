"""Prepare an optional, verified VoiceModels.bundle before building the iPhone app."""

import argparse
import hashlib
import json
from http.client import HTTPException
from pathlib import Path
from tempfile import TemporaryDirectory
from time import sleep
from urllib.request import Request, urlopen

PHONE = Path(__file__).resolve().parents[1] / "Phone"
BASE = "https://huggingface.co/FluidInference/speaker-diarization-coreml/resolve"
LIMIT = 16 * 1024 * 1024  # Both pinned weights are smaller than 8 MiB.


def download(url, digest):
    data = bytearray()
    for attempt in range(6):
        headers = {"User-Agent": "DayEcho/1.0"}
        if data:
            headers["Range"] = f"bytes={len(data)}-"
        try:
            with urlopen(Request(url, headers=headers), timeout=90) as src:
                if src.status == 200:
                    data.clear()  # Server ignored Range.
                elif not src.headers.get("Content-Range", "").startswith(f"bytes {len(data)}-"):
                    raise SystemExit("服务器返回的文件范围不匹配。")
                while chunk := src.read(64 * 1024):
                    data.extend(chunk)
                    if len(data) > LIMIT:
                        raise SystemExit("模型文件过大。")
                if hashlib.sha256(data).hexdigest() == digest:
                    return data
                # A bounded read can return a partial file without raising an error.
                if not src.length:
                    data.clear()
        except (OSError, HTTPException):
            if attempt == 5:
                raise
            sleep(min(2 ** attempt, 4))
    raise SystemExit(f"无法下载完整的模型文件 {url.rsplit('/', 1)[-1]}")


def verify(folder, files):
    found = set()
    for path in folder.rglob("*"):
        if path.is_symlink():
            raise SystemExit(f"拒绝模型目录中的符号链接 {path.name}")
        if path.is_file():
            name = path.relative_to(folder).as_posix()
            if (name not in files or path.stat().st_size > LIMIT
                    or hashlib.sha256(path.read_bytes()).hexdigest() != files[name]):
                raise SystemExit(f"文件不在清单中或校验失败 {name}")
            found.add(name)
    if found != set(files):
        raise SystemExit(f"模型缺少文件 {sorted(files.keys() - found)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, help="从本地模型目录复制，跳过网络下载")
    parser.add_argument("--destination", type=Path, default=PHONE / "VoiceModels.bundle",
                        help="目标包路径，已有目录只校验，不覆盖")
    args = parser.parse_args()
    target = args.destination
    manifest = json.loads((PHONE / "VoiceModels.json").read_text())
    files = manifest["files"]
    if target.is_symlink():
        raise SystemExit("拒绝使用符号链接作为目标路径。")
    if target.exists():
        verify(target, files)
    else:
        target.parent.mkdir(parents=True, exist_ok=True)
        with TemporaryDirectory(dir=target.parent, prefix=".voice-") as tmp:
            bundle = Path(tmp) / "VoiceModels.bundle"
            for name in files:
                if Path(name).is_absolute() or ".." in Path(name).parts:
                    raise SystemExit("模型清单路径无效。")
                path = bundle / name
                path.parent.mkdir(parents=True, exist_ok=True)
                url = f"{BASE}/{manifest['revision']}/{name}"
                if args.source:
                    with (args.source / name).open("rb") as src:
                        data = src.read(LIMIT + 1)
                else:
                    data = download(url, files[name])
                if len(data) > LIMIT:
                    raise SystemExit(f"模型文件过大 {name}")
                path.write_bytes(data)
            verify(bundle, files)
            bundle.rename(target)
    print(f"已核对 {len(files)} 个模型文件 {target}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, HTTPException) as error:
        raise SystemExit(f"准备模型失败，未替换现有文件。{error}") from None
