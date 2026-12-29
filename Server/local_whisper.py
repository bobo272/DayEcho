"""Opt-in, one-file transcription with the installed open-source Whisper CLI on macOS."""

import hashlib
import json
import math
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import threading

from engine import Problem, audio_seconds


# The multilingual small.pt published in openai/whisper's _MODELS. Never load an
# arbitrary checkpoint or pass a model name which could trigger a download.
MODEL_SHA256 = "9ecf779972d90ba49c06d968637d720dd632c55bbf19d441fb42bf17a411e794"


def checked_model():
    cache = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache")
    path = (cache / "whisper" / "small.pt").absolute()
    digest = hashlib.sha256()
    try:
        with path.open("rb") as f:
            for chunk in iter(lambda: f.read(1024 * 1024), b""):
                digest.update(chunk)
    except OSError:
        raise ValueError("未找到本机 Whisper 多语言 small.pt，请先按 Server/README.md 准备模型。")
    if digest.hexdigest() != MODEL_SHA256:
        raise ValueError("本机 Whisper small.pt 与官方文件不符，请检查模型。")
    return path


def segments(result, seconds):
    rows = result.get("segments") if isinstance(result, dict) else None
    if not isinstance(rows, list) or len(rows) > 5000:
        raise ValueError("invalid segments")
    output = []
    total = 0
    for row in rows:
        if not isinstance(row, dict) or not isinstance(row.get("text"), str):
            raise ValueError("invalid segment")
        start = row.get("start")
        if type(start) not in (int, float) or not 0 <= start < seconds or not math.isfinite(start):
            raise ValueError("invalid time")
        stamp = min(round(start * 1000), seconds * 1000 - 1)
        text = row["text"].strip()
        if not text:
            continue
        total += len(text.encode())
        if total > 500_000 or (output and stamp < output[-1]["milliseconds"]):
            raise ValueError("invalid transcript")
        if output and stamp == output[-1]["milliseconds"]:
            output[-1]["text"] += " " + text
        else:
            output.append({"milliseconds": stamp, "text": text})
    if not output:
        raise Problem(422, "Whisper 未识别到文字。可回听后在手机补写。")
    return output


class LocalWhisper:
    def __init__(self):
        self.cli = shutil.which("whisper")
        ffmpeg = shutil.which("ffmpeg")
        if not self.cli or not ffmpeg:
            raise ValueError("未找到 whisper 或 ffmpeg，请按 Server/README.md 准备本机转写。")
        self.path = str(Path(ffmpeg).absolute().parent) + ":/usr/bin:/bin"
        self.cli = str(Path(self.cli).absolute())
        self.model = checked_model()
        self.lock = threading.Lock()

    def transcribe(self, data):
        if not self.lock.acquire(blocking=False):
            raise Problem(409, "Mac 正在转写另一段录音，请稍后再试。")
        try:
            seconds = audio_seconds(data)
            if checked_model() != self.model:
                raise ValueError("changed model")
            with tempfile.TemporaryDirectory(prefix="DayEchoWhisper-") as folder:
                root = Path(folder)
                # Decode as a single local PCM track before invoking Whisper. No
                # credentials, network URLs, caller filenames or text in the child environment.
                def run(command, timeout):
                    subprocess.run(command, cwd=root, check=True, timeout=timeout,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                   env={"PATH": self.path, "HOME": folder, "TMPDIR": folder, "LC_ALL": "en_US.UTF-8"})

                (root / "input.m4a").write_bytes(data)
                run(["/usr/bin/afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1",
                     "input.m4a", "speech.wav"], 30)
                run([self.cli, "speech.wav", "--model", str(self.model), "--language", "zh",
                     "--task", "transcribe", "--device", "cpu", "--threads", "3", "--fp16", "False",
                     "--temperature", "0", "--temperature_increment_on_fallback", "None", "--beam_size", "3",
                     "--output_format", "json", "--output_dir", folder, "--verbose", "False"], 780)
                output = root / "speech.json"
                if output.stat().st_size > 12_000_000:
                    raise ValueError("oversized result")
                return segments(json.loads(output.read_bytes()), seconds)
        except (OSError, subprocess.SubprocessError, ValueError, RecursionError):
            raise Problem(422, "Mac 本机转写未完成。请检查录音和 Whisper 安装，未调用云端转写。")
        finally:
            self.lock.release()
