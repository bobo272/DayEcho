"""No external tools, real model or microphone needed."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
import wave
from unittest.mock import patch

from engine import Problem
import local_whisper as local


class WhisperTests(unittest.TestCase):
    def test_near_silence_and_soft_speech_boundary(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "speech.wav"
            for sample in (0, 15, 16, -17):
                with wave.open(str(path), "wb") as audio:
                    audio.setparams((1, 2, 16000, 0, "NONE", ""))
                    audio.writeframes(b"\0\0" * 16000 + sample.to_bytes(2, "little", signed=True) * 1600)
                self.assertEqual(local.has_signal(path), abs(sample) >= 16)
            # Extensible PCM with odd-sized metadata, as distinct from a fixed 44-byte header.
            raw = path.read_bytes()
            fmt = b"\xfe\xff" + raw[22:36] + b"\x16\0\x10\0\x04\0\0\0" + bytes.fromhex(
                "0100000000001000800000aa00389b71")
            body = b"WAVEfmt " + len(fmt).to_bytes(4, "little") + fmt + b"JUNK\x01\0\0\0a\0" + raw[36:]
            path.write_bytes(b"RIFF" + len(body).to_bytes(4, "little") + body)
            self.assertTrue(local.has_signal(path))
            path.write_bytes(path.read_bytes()[:70])
            with self.assertRaises(ValueError):
                local.has_signal(path)

    def test_repetition_must_dominate_a_long_result(self):
        rows = [{"start": i, "text": "重复"} for i in range(16)]
        self.assertEqual(len(local.segments({"segments": rows[:11]}, 30)), 11)
        with self.assertRaisesRegex(Problem, "大量重复"):
            local.segments({"segments": rows}, 30)
        rows.extend({"start": i, "text": str(i)} for i in range(16, 21))
        self.assertEqual(len(local.segments({"segments": rows}, 30)), 21)

    def test_only_verified_local_models(self):
        with tempfile.TemporaryDirectory() as folder, patch.dict(os.environ, {"XDG_CACHE_HOME": folder}):
            path = Path(folder) / "whisper/small.pt"
            with self.assertRaises(ValueError):
                local.checked_model()
            path.parent.mkdir()
            path.write_bytes(b"sample")
            with self.assertRaises(ValueError):
                local.checked_model()
            with patch.object(local, "MODEL_SHA256", hashlib.sha256(b"sample").hexdigest()):
                self.assertEqual(local.checked_model(), path)
            with patch("shutil.which", return_value=None), self.assertRaises(ValueError):
                local.LocalWhisper()

    def test_index_and_equal_start_times(self):
        rows = [{"start": 0.29, "text": "上午 "}, {"start": 0.29, "text": "八点"},
                {"start": 2, "text": " "}, {"start": 15.8, "text": "圖書館"}]
        self.assertEqual(local.segments({"segments": rows}, 20),
                         [{"milliseconds": 290, "text": "上午 八点"}, {"milliseconds": 15800, "text": "圖書館"}])

    def test_invalid_output_does_not_create_a_partial_transcript(self):
        for start in [-1, None, 30, float("inf"), float("nan"), True, "1", 0.1]:
            with self.assertRaises(ValueError):
                local.segments({"segments": [{"start": 2, "text": "一"}, {"start": start, "text": "二"}]}, 30)
        for rows in [None, [None], [{"start": 0, "text": None}], [{"start": 1, "text": "字" * 200_000}]]:
            with self.assertRaises(ValueError):
                local.segments({"segments": rows}, 30)
        with self.assertRaises(Problem):
            local.segments({"segments": []}, 30)

    def test_cleanup_after_success_failure_or_timeout_and_no_credential_inheritance(self):
        calls = []
        def run(cmd, **options):
            folder = Path(options["cwd"])
            calls.append(folder)
            self.assertEqual(folder.stat().st_mode & 0o077, 0)
            self.assertEqual(options["env"]["HOME"], str(folder))
            self.assertNotIn("DAYECHO_TOKEN", options["env"])
            self.assertNotIn("OPENAI_API_KEY", options["env"])
            self.assertEqual(options["stderr"], subprocess.DEVNULL)
            self.assertEqual((folder / "input.m4a").read_bytes(), b"fake")
            if cmd[0] == "/usr/bin/afconvert":
                return
            self.assertEqual(cmd[1], "speech.wav")
            self.assertEqual(cmd[cmd.index("--model") + 1], "/mock/small.pt")
            if failure:
                raise failure
            result = {"segments": [{"start": 1, "text": "回听"}]}
            (folder / "speech.json").write_text(json.dumps(result))

        with patch.dict(os.environ, {"OPENAI_API_KEY": "not-real", "DAYECHO_TOKEN": "not-real"}), \
                patch("shutil.which", side_effect=lambda tool: "/mock/" + tool), \
                patch.object(local, "checked_model", return_value=Path("/mock/small.pt")), \
                patch.object(local, "audio_seconds", return_value=10), patch("subprocess.run", side_effect=run), \
                patch.object(local, "has_signal", return_value=False) as signal:
            model = local.LocalWhisper()
            with model.lock, self.assertRaises(Problem) as error:
                model.transcribe(b"fake")
            self.assertEqual(error.exception.status, 409)
            self.assertFalse(calls)
            with self.assertRaisesRegex(Problem, "接近静音"):
                model.transcribe(b"fake")
            self.assertEqual(len(calls), 1)
            signal.return_value = True
            for failure in [OSError("private"), subprocess.TimeoutExpired("private", 10), None]:
                if failure:
                    with self.assertRaises(Problem) as error:
                        model.transcribe(b"fake")
                    self.assertNotIn("private", str(error.exception))
                else:
                    self.assertEqual(model.transcribe(b"fake"), [{"milliseconds": 1000, "text": "回听"}])
                self.assertFalse(model.lock.locked())
                self.assertTrue(calls and all(not folder.exists() for folder in calls))
