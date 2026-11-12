#!/usr/bin/env python3
"""Synthesizes the Evolution game sound effects into LifeOS/Resources/Sounds (16-bit mono WAV)."""
import wave, pathlib
import numpy as np

RATE = 22050
OUT = pathlib.Path(__file__).resolve().parent.parent / "LifeOS" / "Resources" / "Sounds"
rng = np.random.default_rng(7)

def t(d): return np.linspace(0, d, int(RATE * d), endpoint=False)
def env(n, attack=0.01, power=2.0):
    x = np.linspace(0, 1, n)
    a = np.clip(x / max(attack, 1e-4), 0, 1)
    return a * (1 - x) ** power
def tone(freq, d, shape="sine"):
    x = t(d)
    phase = 2 * np.pi * np.cumsum(np.broadcast_to(freq, x.shape)) / RATE
    if shape == "square": return np.sign(np.sin(phase)) * 0.6
    if shape == "tri": return 2 / np.pi * np.arcsin(np.sin(phase))
    return np.sin(phase)
def noise(d, smooth=1):
    x = rng.uniform(-1, 1, int(RATE * d))
    if smooth > 1: x = np.convolve(x, np.ones(smooth) / smooth, mode="same")
    return x
def glide(a, b, d): return np.linspace(a, b, int(RATE * d))
def seq(*parts): return np.concatenate(parts)
def save(name, data, gain=0.8):
    data = data / max(np.max(np.abs(data)), 1e-6) * gain
    with wave.open(str(OUT / f"{name}.wav"), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes((data * 32767).astype("<i2").tobytes())

def note(freq, d, shape="tri", power=1.5):
    s = tone(freq, d, shape); return s * env(len(s), 0.02, power)

OUT.mkdir(parents=True, exist_ok=True)
n = noise(0.13, 6); save("evo_throw", n * env(len(n), 0.2, 1.5) * (0.6 + 0.4 * tone(glide(900, 300, 0.13), 0.13)), 0.45)
h = tone(glide(220, 70, 0.09), 0.09) + 0.5 * noise(0.09, 3); save("evo_hit", h * env(len(h), 0.01, 3), 0.6)
save("evo_pickup", tone(glide(880, 1500, 0.08), 0.08) * env(int(RATE * 0.08), 0.05, 1.2), 0.4)
save("evo_levelup", seq(*[note(f, 0.11) for f in (523, 659, 784)], note(1047, 0.32, power=2)), 0.7)
hu = tone(glide(180, 90, 0.22), 0.22, "square") + 0.4 * noise(0.22, 4); save("evo_hurt", hu * env(len(hu), 0.02, 1.5), 0.7)
d = noise(0.26, 10); save("evo_dash", d * env(len(d), 0.35, 1.2) * (0.5 + 0.5 * tone(glide(300, 1200, 0.26), 0.26)), 0.5)
x = t(0.95); r = (tone(glide(95, 55, 0.95), 0.95, "square") * (0.6 + 0.4 * np.sin(2 * np.pi * 23 * x)) + 0.5 * noise(0.95, 12))
save("evo_roar", r * env(len(r), 0.12, 1.3), 0.85)
dr = tone(glide(140, 50, 0.22), 0.22) * env(int(RATE * 0.22), 0.01, 2.5); save("evo_wave", seq(dr, dr * 0.8, dr * 1.1), 0.8)
save("evo_victory", seq(*[note(f, 0.13) for f in (523, 523, 659, 784)], note(659, 0.13), note(1047, 0.6, power=2)), 0.75)
save("evo_defeat", seq(*[note(f, 0.22, "sine") for f in (392, 349, 311)], note(262, 0.6, "sine", 2)), 0.7)
for f in sorted(OUT.glob("*.wav")): print(f.name, f.stat().st_size)
