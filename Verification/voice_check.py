"""Run optional, offline Core ML speaker checks on macOS using synthetic Mandarin."""

import os
from pathlib import Path
import subprocess
import tempfile
import wave


ROOT = Path(__file__).resolve().parents[1]
VOICES = ("Tingting", "Eddy")
TEXTS = {
    "enroll": (
        "我们今天下午要准备一场校园摄影展。我想先把昨晚选好的风景照片放在入口的左侧，人物照片挂在里面。"
        "上次商量的时候大家说用白纸打印海报，后来有人提出深色纸配浅色字会更醒目。"
        "具体选哪一种，还得把样张放到展厅的灯光下比较。我已经借到了两把梯子，麻烦你带一卷胶带和一把剪刀。"
        "明天上午九点，我们在图书馆门口见面。如果下雨，就直接去一楼的咖啡店。"
        "对了，展览结束之后还要把现场的展架搬回仓库，记得提醒我找管理员借钥匙。"
    ),
    "probe": (
        "周末去山里徒步的时候，最好带上水和一件轻便的外套。天气预报说明天清晨会有雾，接近中午的时候就会散开。"
        "我们可以坐第一班公交车到公园北门，再沿着河边的小路向山上走。"
        "路上的木桥去年秋天刚翻修过，桥下有几只鸭子，经常游到芦苇丛里。"
        "走到山顶大概要两个小时，中途有一处可以休息的小亭子。我准备了几个三明治，大家可以在那里吃点东西。"
        "下山后如果还有时间，我们就去车站旁边的书店转一转，看看有没有介绍植物和昆虫的图册。"
    ),
}


def fixtures(folder):
    voices = subprocess.check_output(["/usr/bin/say", "-v", "?"], text=True).splitlines()
    probes = []
    for name in VOICES:
        voice = next((s.split("zh_CN")[0].strip() for s in voices
                      if s.startswith(name + " ") and "zh_CN" in s), None)
        if not voice:
            raise SystemExit(f"请先安装 macOS 普通话系统语音 {name}（zh_CN）。")
        for kind, text in TEXTS.items():
            path = folder / f"{name}-{kind}.wav"
            subprocess.run(["/usr/bin/say", "-v", voice, "-r", "165", "--file-format=WAVE",
                            "--data-format=LEI16@16000", "-o", path, text], check=True, timeout=60)
            with wave.open(str(path)) as audio:
                if (audio.getnchannels(), audio.getsampwidth(), audio.getframerate()) != (1, 2, 16000):
                    raise SystemExit("合成音频格式不符合预期。")
                if audio.getnframes() < 30 * 16000:
                    raise SystemExit(f"{name} 合成音频不足 30 秒。")
                if kind == "probe":
                    probes.append(audio.readframes(30 * 16000))

    def write(name, data):
        with wave.open(str(folder / name), "wb") as audio:
            audio.setparams((1, 2, 16000, 0, "NONE", ""))
            audio.writeframes(data)

    # Each ten-second inference window contains two distinct five-second turns.
    second = 16000 * 2
    write("turns.wav", b"".join(p[i * second:(i + 5) * second]
                               for i in range(0, 20, 5) for p in probes))
    # Match AudioPipeline's mono 32 kbps AAC at the same rates as AudioCheck.
    for rate in (16000, 44100, 48000):
        subprocess.run(["/usr/bin/afconvert", "-f", "m4af", "-d", f"aac@{rate}",
                        "-c", "1", "-b", "32000", folder / "turns.wav", folder / f"turns-{rate}.m4a"],
                       check=True, timeout=30)
    write("silence.wav", bytes(20 * second))
    write("short.wav", probes[0][:second])


def main():
    os.umask(0o077)
    models = ROOT / "Phone/VoiceModels.bundle"
    if not models.is_dir():
        raise SystemExit("请先运行 python3 -B Verification/prepare_voice_models.py 准备模型。")
    subprocess.run(["/usr/bin/python3", "-B", ROOT / "Verification/prepare_voice_models.py",
                    "--source", models, "--destination", models], check=True)
    with tempfile.TemporaryDirectory(prefix="DayEchoVoice-") as tmp:
        folder = Path(tmp)
        fixtures(folder)
        binary = folder / "VoiceCheck"
        subprocess.run(["/usr/bin/xcrun", "swiftc", "-swift-version", "5", "-parse-as-library",
                        *sorted((ROOT / "Shared").glob("*.swift")), ROOT / "Phone/OwnerRecognition.swift",
                        ROOT / "Phone/ConversationPlayer.swift", ROOT / "Verification/VoiceCheck.swift",
                        "-o", binary], cwd=folder, check=True, timeout=180)
        subprocess.run([binary, models], cwd=folder, check=True, timeout=120)


if __name__ == "__main__":
    main()
