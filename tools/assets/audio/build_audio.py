"""Generate original, warm CC0-1.0 BGM tracks, urban ambient loops & spatial SFX for NYC Ride.

Outputs OGG Vorbis loops (via ffmpeg) and WAV one-shots under game/assets/audio/city/
Total footprint < 4 MB. All music/audio is 100% original procedural synthesis (CC0-1.0).

Tracks:
  - bgm_day_lofi.ogg      Warm Rhodes electric piano + upright bass + brushed lo-fi groove (84 BPM)
  - bgm_park_ambient.ogg  Airy sunlit pads + soft acoustic plucks for Central Park / mornings
  - bgm_night_jazz.ogg    Nocturnal chill jazz Rhodes + deep bass + gentle electronic pulse (74 BPM)
  - amb_city_bed.ogg      Distant Manhattan low traffic hum
  - amb_park_birds.ogg    Soft Central Park breeze & distant songbirds
  - amb_rain_loop.ogg     Gentle rain patter on asphalt & foliage
  - sfx_crowd_murmur.ogg  Soft sidewalk pedestrian murmur bed
  - sfx_car_pass.wav      Passing vehicle tire/air whoosh (for spatial AudioStreamPlayer3D)
  - sfx_horn_1.wav        Distant NYC dual-tone car horn (short)
  - sfx_horn_2.wav        Distant NYC dual-tone car horn (soft double-tap)
"""
import math
import subprocess
import tempfile
import wave
from pathlib import Path

import numpy as np

SR = 22050
OUT_DIR = Path("game/assets/audio/city")


def midi_to_hz(m):
    return 440.0 * (2.0 ** ((m - 69.0) / 12.0))


def one_pole_lp(sig, cutoff_hz):
    rc = 1.0 / (2.0 * math.pi * max(cutoff_hz, 20.0))
    dt = 1.0 / SR
    a = dt / (rc + dt)
    out = np.empty_like(sig)
    y = 0.0
    for i in range(len(sig)):
        y += a * (sig[i] - y)
        out[i] = y
    return out


def fft_bandpass(sig, lo_hz, hi_hz):
    f = np.fft.rfftfreq(len(sig), 1.0 / SR)
    spec = np.fft.rfft(sig)
    mask = np.clip((f - lo_hz) / max(lo_hz * 0.4, 20.0), 0.0, 1.0) * np.clip((hi_hz - f) / max(hi_hz * 0.35, 60.0), 0.0, 1.0)
    return np.fft.irfft(spec * mask, n=len(sig)).astype(np.float32)


def add_reverb(stereo, wet=0.28):
    """Lush multi-tap stereo feedback-like echo/plate reverb via vector shifts."""
    out = stereo.copy()
    taps = [(0.043, 0.22, 0), (0.067, 0.19, 1), (0.113, 0.15, 0), (0.157, 0.13, 1), (0.221, 0.10, 0), (0.293, 0.08, 1)]
    n = stereo.shape[0]
    rev = np.zeros_like(stereo)
    for delay_s, g, ch_swap in taps:
        d = int(delay_s * SR) % n
        shifted = np.roll(stereo, d, axis=0)
        if ch_swap:
            shifted = shifted[:, ::-1]
        rev += shifted * g
    rev[:, 0] = fft_bandpass(rev[:, 0], 140.0, 4200.0)
    rev[:, 1] = fft_bandpass(rev[:, 1], 140.0, 4200.0)
    return out * (1.0 - wet * 0.4) + rev * wet


def seamless_loop_fade(stereo, fade_s=1.2):
    """Wrap-around crossfade so looping has zero clicks or pops."""
    n = stereo.shape[0]
    fl = min(int(fade_s * SR), n // 4)
    head = stereo[:fl].copy()
    tail = stereo[-fl:].copy()
    t = np.linspace(0.0, 1.0, fl, dtype=np.float32)[:, None]
    w_in = np.sin(t * math.pi * 0.5)
    w_out = np.cos(t * math.pi * 0.5)
    out = stereo[:n - fl].copy()
    out[:fl] = head * w_in + tail * w_out
    return out


def rhodes_note(freq, dur_s, vel=0.55):
    n = int(dur_s * SR)
    t = np.arange(n, dtype=np.float32) / SR
    # Soft electric piano tine transient + warm body + slight tremolo
    env_body = (1.0 - np.exp(-t * 140.0)) * np.exp(-t * 1.35)
    env_tine = (1.0 - np.exp(-t * 400.0)) * np.exp(-t * 9.5)
    body = np.sin(2 * math.pi * freq * t) + 0.28 * np.sin(2 * math.pi * freq * 2.001 * t) * np.exp(-t * 2.2)
    tine = 0.14 * np.sin(2 * math.pi * freq * 3.0 * t + 0.35 * np.sin(2 * math.pi * freq * 7.0 * t) * np.exp(-t * 18.0))
    sig = (body * env_body + tine * env_tine) * vel
    fade_out = min(int(0.06 * SR), n // 4)
    if fade_out > 0:
        sig[-fade_out:] *= np.linspace(1.0, 0.0, fade_out, dtype=np.float32)
    return sig


def bass_note(freq, dur_s, vel=0.5):
    n = int(dur_s * SR)
    t = np.arange(n, dtype=np.float32) / SR
    env = (1.0 - np.exp(-t * 95.0)) * np.exp(-t * 2.6)
    sig = (np.sin(2 * math.pi * freq * t) + 0.35 * np.sin(2 * math.pi * freq * 2.0 * t) * np.exp(-t * 4.5)) * env * vel
    return sig


def add_stereo(buf, start_s, mono, pan=0.0):
    n = buf.shape[0]
    i0 = int(start_s * SR)
    l_g = math.cos((pan + 1.0) * math.pi * 0.25)
    r_g = math.sin((pan + 1.0) * math.pi * 0.25)
    m = len(mono)
    idx = (i0 + np.arange(m)) % n
    np.add.at(buf[:, 0], idx, mono * l_g)
    np.add.at(buf[:, 1], idx, mono * r_g)


def lofi_kick(rng):
    n = int(0.18 * SR)
    t = np.arange(n, dtype=np.float32) / SR
    f = 46.0 + 78.0 * np.exp(-t * 36.0)
    ph = np.cumsum(f) * (2.0 * math.pi / SR)
    return (np.sin(ph) * np.exp(-t * 16.0) * 0.42).astype(np.float32)


def lofi_snare(rng):
    n = int(0.14 * SR)
    t = np.arange(n, dtype=np.float32) / SR
    noise = fft_bandpass(rng.normal(0.0, 1.0, n).astype(np.float32), 600.0, 4200.0)
    return (noise * np.exp(-t * 24.0) * 0.22 + np.sin(2 * math.pi * 195.0 * t) * np.exp(-t * 34.0) * 0.14).astype(np.float32)


def lofi_hat(rng, amp=0.09):
    n = int(0.06 * SR)
    t = np.arange(n, dtype=np.float32) / SR
    noise = fft_bandpass(rng.normal(0.0, 1.0, n).astype(np.float32), 4500.0, 9800.0)
    return (noise * np.exp(-t * 58.0) * amp).astype(np.float32)


def normalize_stereo(buf, peak=0.82):
    m = float(np.max(np.abs(buf)))
    if m > 1e-6:
        buf = buf * (peak / m)
    return np.clip(buf, -0.99, 0.99)


def write_wav_and_ogg(stereo, ogg_path, wav_only=False):
    pcm = (normalize_stereo(stereo) * 32767.0).astype(np.int16)
    ch = 2 if pcm.ndim == 2 else 1
    if wav_only:
        ogg_path.parent.mkdir(parents=True, exist_ok=True)
        with wave.open(str(ogg_path), "wb") as wf:
            wf.setnchannels(ch)
            wf.setsampwidth(2)
            wf.setframerate(SR)
            wf.writeframes(pcm.tobytes())
        print(f"  {ogg_path.name:24s} ({ogg_path.stat().st_size // 1024:4d} KB)")
        return
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tf:
        tmp = Path(tf.name)
    try:
        with wave.open(str(tmp), "wb") as wf:
            wf.setnchannels(ch)
            wf.setsampwidth(2)
            wf.setframerate(SR)
            wf.writeframes(pcm.tobytes())
        ogg_path.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ["ffmpeg", "-y", "-loglevel", "error", "-i", str(tmp), "-c:a", "libvorbis", "-q:a", "4", str(ogg_path)],
            check=True,
        )
        print(f"  {ogg_path.name:24s} ({ogg_path.stat().st_size // 1024:4d} KB)")
    finally:
        tmp.unlink(missing_ok=True)


def build_bgm_day_lofi(rng):
    bpm = 84.0
    beat = 60.0 / bpm
    bar = beat * 4.0
    bars = 8
    total_s = bar * bars + 1.2
    buf = np.zeros((int(total_s * SR), 2), dtype=np.float32)

    # Classic sunny Manhattan jazz-hop progression: Fmaj9 - Em7 - Dm9 - Cmaj9
    chords = [
        (41, [57, 60, 64, 67]),
        (40, [55, 59, 62, 67]),
        (38, [53, 57, 60, 64]),
        (36, [52, 55, 59, 62]),
        (41, [57, 60, 64, 69]),
        (43, [55, 59, 62, 65]),
        (40, [55, 59, 62, 64]),
        (38, [53, 57, 60, 64]),
    ]
    kick = lofi_kick(rng)
    snare = lofi_snare(rng)

    for bi, (root, notes) in enumerate(chords):
        t0 = bi * bar
        # Slightly strummed Rhodes chord
        for k, mn in enumerate(notes):
            add_stereo(buf, t0 + k * 0.024, rhodes_note(midi_to_hz(mn), bar * 0.92, vel=0.21), pan=-0.35 + k * 0.24)
        # Warm upbeat chord echo on beat 2.5
        if bi % 2 == 1:
            for k, mn in enumerate(notes[1:]):
                add_stereo(buf, t0 + beat * 2.5 + k * 0.018, rhodes_note(midi_to_hz(mn), beat * 1.4, vel=0.12), pan=0.2 - k * 0.18)
        # Gentle melody motif
        mel_m = notes[(bi * 2) % len(notes)] + 12
        add_stereo(buf, t0 + beat * 1.5, rhodes_note(midi_to_hz(mel_m), beat * 1.2, vel=0.13), pan=0.22)
        if bi % 2 == 0:
            add_stereo(buf, t0 + beat * 3.0, rhodes_note(midi_to_hz(mel_m + 2), beat * 0.9, vel=0.11), pan=-0.18)
        # Walking warm bass
        add_stereo(buf, t0, bass_note(midi_to_hz(root), beat * 2.1, vel=0.38), pan=0.0)
        add_stereo(buf, t0 + beat * 2.5, bass_note(midi_to_hz(root + 7), beat * 1.4, vel=0.28), pan=0.0)
        # Brushed lo-fi pocket drums
        add_stereo(buf, t0, kick, pan=0.0)
        add_stereo(buf, t0 + beat * 2.5, kick * 0.72, pan=0.0)
        add_stereo(buf, t0 + beat * 1.0, snare, pan=-0.06)
        add_stereo(buf, t0 + beat * 3.0, snare, pan=0.06)
        for h in range(8):
            sw = 0.025 if h % 2 == 1 else 0.0
            add_stereo(buf, t0 + h * (beat * 0.5) + sw, lofi_hat(rng, 0.075 if h % 2 == 0 else 0.055), pan=0.15 if h % 2 == 0 else -0.15)

    # Gentle warm vinyl atmosphere
    vinyl = fft_bandpass(rng.normal(0.0, 0.008, buf.shape[0]).astype(np.float32), 500.0, 3800.0)
    buf[:, 0] += vinyl
    buf[:, 1] += vinyl
    buf = add_reverb(buf, wet=0.26)
    buf = seamless_loop_fade(buf, 1.2)
    write_wav_and_ogg(buf, OUT_DIR / "bgm_day_lofi.ogg")


def build_bgm_park_ambient(rng):
    total_s = 25.2
    n = int(total_s * SR)
    t = np.arange(n, dtype=np.float32) / SR
    buf = np.zeros((n, 2), dtype=np.float32)

    # Airy Central Park morning chords: Cmaj9 -> Gadd9 -> Am9 -> Fmaj9
    chords = [
        [48, 55, 59, 62, 64],
        [43, 50, 55, 57, 59],
        [45, 52, 55, 59, 60],
        [41, 48, 52, 55, 57],
    ]
    seg_s = 6.0
    for ci, notes in enumerate(chords):
        t0 = ci * seg_s
        ns = int(seg_s * 1.18 * SR)
        tt = np.arange(ns, dtype=np.float32) / SR
        env = np.sin(np.clip(tt / (seg_s * 1.18), 0.0, 1.0) * math.pi) ** 1.4
        pad_l = np.zeros(ns, dtype=np.float32)
        pad_r = np.zeros(ns, dtype=np.float32)
        for k, mn in enumerate(notes):
            f = midi_to_hz(mn)
            pad_l += np.sin(2 * math.pi * f * 0.9985 * tt + k) * (0.14 if k > 0 else 0.19)
            pad_r += np.sin(2 * math.pi * f * 1.0015 * tt + k * 1.3) * (0.14 if k > 0 else 0.19)
        pad_l *= env
        pad_r *= env
        i0 = int(t0 * SR)
        idx = (i0 + np.arange(ns)) % n
        np.add.at(buf[:, 0], idx, pad_l)
        np.add.at(buf[:, 1], idx, pad_r)
        # Soft harp-like acoustic plucks floating over the pad
        for p_idx in range(4):
            mn = notes[1 + (p_idx + ci) % (len(notes) - 1)] + 12
            add_stereo(buf, t0 + 0.6 + p_idx * 1.32, rhodes_note(midi_to_hz(mn), 2.8, vel=0.14), pan=-0.5 + p_idx * 0.33)

    buf = add_reverb(buf, wet=0.42)
    buf = seamless_loop_fade(buf, 1.2)
    write_wav_and_ogg(buf, OUT_DIR / "bgm_park_ambient.ogg")


def build_bgm_night_jazz(rng):
    bpm = 74.0
    beat = 60.0 / bpm
    bar = beat * 4.0
    bars = 8
    total_s = bar * bars + 1.2
    buf = np.zeros((int(total_s * SR), 2), dtype=np.float32)

    # Smooth nocturnal minor jazz: Dm9 - Gm9 - C13 - Fmaj9
    chords = [
        (38, [53, 57, 60, 64]),
        (43, [53, 58, 62, 65]),
        (36, [52, 58, 62, 69]),
        (41, [52, 57, 60, 64]),
        (38, [53, 57, 60, 64]),
        (45, [55, 60, 64, 67]),
        (38, [53, 57, 60, 65]),
        (43, [53, 58, 62, 64]),
    ]
    kick = lofi_kick(rng)
    for bi, (root, notes) in enumerate(chords):
        t0 = bi * bar
        for k, mn in enumerate(notes):
            add_stereo(buf, t0 + k * 0.032, rhodes_note(midi_to_hz(mn), bar * 0.96, vel=0.19), pan=-0.42 + k * 0.28)
        # Soft nocturnal bell reply
        mel = notes[-1] + 12 if bi % 2 == 0 else notes[1] + 12
        add_stereo(buf, t0 + beat * 2.0, rhodes_note(midi_to_hz(mel), beat * 2.1, vel=0.13), pan=0.30 if bi % 2 == 0 else -0.30)
        # Deep sub-upright bass
        add_stereo(buf, t0, bass_note(midi_to_hz(root), beat * 3.2, vel=0.40), pan=0.0)
        # Gentle heartbeat kick + ride shimmer
        add_stereo(buf, t0, kick * 0.72, pan=0.0)
        for h in range(4):
            add_stereo(buf, t0 + h * beat, lofi_hat(rng, 0.045), pan=0.22 if h % 2 == 0 else -0.22)
        add_stereo(buf, t0 + beat * 2.66, lofi_hat(rng, 0.035), pan=-0.12)

    buf = add_reverb(buf, wet=0.36)
    buf = seamless_loop_fade(buf, 1.2)
    write_wav_and_ogg(buf, OUT_DIR / "bgm_night_jazz.ogg")


def build_ambient_loops(rng):
    # 1. Distant Manhattan city bed (low brown/pink traffic hum)
    dur = 12.0
    n = int(dur * SR)
    t = np.arange(n, dtype=np.float32) / SR
    l = fft_bandpass(rng.normal(0.0, 1.0, n).astype(np.float32), 45.0, 480.0)
    r = fft_bandpass(rng.normal(0.0, 1.0, n).astype(np.float32), 45.0, 480.0)
    swell = 0.78 + 0.22 * np.sin(2 * math.pi * t / dur * 2.0)
    city = np.stack([l * swell, r * np.roll(swell, n // 4)], axis=1)
    write_wav_and_ogg(seamless_loop_fade(city, 1.0), OUT_DIR / "amb_city_bed.ogg")

    # 2. Central Park breeze + distant songbirds
    b_l = fft_bandpass(rng.normal(0.0, 0.35, n).astype(np.float32), 320.0, 1600.0)
    b_r = fft_bandpass(rng.normal(0.0, 0.35, n).astype(np.float32), 320.0, 1600.0)
    park = np.stack([b_l, b_r], axis=1) * 0.45
    for _ in range(11):
        ts = rng.uniform(0.6, dur - 1.4)
        base_f = rng.uniform(2200.0, 3900.0)
        pan = rng.uniform(-0.85, 0.85)
        for chirp in range(rng.integers(2, 4)):
            cd = rng.uniform(0.08, 0.14)
            cn = int(cd * SR)
            ct = np.arange(cn, dtype=np.float32) / SR
            env = np.sin(ct / cd * math.pi) ** 1.6
            f = base_f + rng.uniform(-200, 650) * (ct / cd)
            ph = np.cumsum(f) * (2.0 * math.pi / SR)
            add_stereo(park, ts + chirp * 0.17, np.sin(ph) * env * rng.uniform(0.10, 0.22), pan=pan)
    park = add_reverb(park, wet=0.38)
    write_wav_and_ogg(seamless_loop_fade(park, 1.0), OUT_DIR / "amb_park_birds.ogg")

    # 3. Gentle rain patter
    rl = fft_bandpass(rng.normal(0.0, 0.8, n).astype(np.float32), 650.0, 6800.0)
    rr = fft_bandpass(rng.normal(0.0, 0.8, n).astype(np.float32), 650.0, 6800.0)
    rain = np.stack([rl, rr], axis=1) * 0.65
    for _ in range(240):
        idx = int(rng.integers(0, n - 40))
        drop = rng.uniform(0.06, 0.22) * np.exp(-np.arange(40) * 0.16)
        ch = int(rng.integers(0, 2))
        rain[idx:idx + 40, ch] += drop * rng.normal(0.5, 0.5)
    write_wav_and_ogg(seamless_loop_fade(rain, 1.0), OUT_DIR / "amb_rain_loop.ogg")

    # 4. Soft sidewalk crowd murmur
    ml = fft_bandpass(rng.normal(0.0, 1.0, n).astype(np.float32), 240.0, 1250.0)
    mr = fft_bandpass(rng.normal(0.0, 1.0, n).astype(np.float32), 240.0, 1250.0)
    mod_l = 0.65 + 0.35 * np.sin(2 * math.pi * t * 2.1 + 0.4) * np.cos(2 * math.pi * t * 0.7)
    mod_r = 0.65 + 0.35 * np.sin(2 * math.pi * t * 1.8 + 1.2) * np.cos(2 * math.pi * t * 0.9)
    crowd = np.stack([ml * mod_l, mr * mod_r], axis=1)
    write_wav_and_ogg(seamless_loop_fade(crowd, 1.0), OUT_DIR / "sfx_crowd_murmur.ogg")


def build_traffic_sfx(rng):
    # Spatial passing car whoosh (mono WAV for AudioStreamPlayer3D)
    n = int(1.6 * SR)
    t = np.arange(n, dtype=np.float32) / SR
    env = np.exp(-((t - 0.78) / 0.30) ** 2)
    noise = fft_bandpass(rng.normal(0.0, 1.0, n).astype(np.float32), 180.0, 2400.0)
    hum = np.sin(2 * math.pi * (92.0 - 26.0 * (t / 1.6)) * t) * 0.25
    whoosh = (noise * 0.75 + hum) * env
    write_wav_and_ogg(whoosh, OUT_DIR / "sfx_car_pass.wav", wav_only=True)

    # Distant softened NYC dual-tone cab horns
    for name, freqs, taps in (
        ("sfx_horn_1.wav", (392.0, 494.0), [(0.0, 0.36)]),
        ("sfx_horn_2.wav", (415.0, 523.0), [(0.0, 0.16), (0.24, 0.26)]),
    ):
        hn = int(0.85 * SR)
        hbuf = np.zeros(hn, dtype=np.float32)
        for ts, dur in taps:
            dn = int(dur * SR)
            dt = np.arange(dn, dtype=np.float32) / SR
            env = np.clip(dt / 0.025, 0.0, 1.0) * np.clip((dur - dt) / 0.045, 0.0, 1.0)
            tone = sum(np.sin(2 * math.pi * f * dt) + 0.32 * np.sin(2 * math.pi * f * 2.0 * dt) for f in freqs) * 0.25 * env
            i0 = int(ts * SR)
            hbuf[i0:i0 + dn] += tone
        hbuf = fft_bandpass(hbuf, 220.0, 1900.0)
        write_wav_and_ogg(hbuf, OUT_DIR / name, wav_only=True)


def main():
    rng = np.random.default_rng(20260403)
    print("=== Generating original NYC Ride BGM & urban ambient audio (CC0-1.0) ===")
    build_bgm_day_lofi(rng)
    build_bgm_park_ambient(rng)
    build_bgm_night_jazz(rng)
    build_ambient_loops(rng)
    build_traffic_sfx(rng)
    print("=== Done ===")


if __name__ == "__main__":
    main()
