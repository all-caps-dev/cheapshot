---
title: Video
description: Read text from a screen recording, choose timestamps or chapters and adjust how much change counts as a new screen.
---

Run this in Terminal with [ffmpeg installed](#requirements).

```bash
cheapturn --video screen.mp4
```

You'll get the words **on screen** with timestamps. Cheapturn skips audio
and separate subtitle tracks. It reads selected frames on your Mac, hides
secrets by default and drops near-duplicates. Sending individual frames as images can cost thousands of
image tokens per frame. Check the transcript before
sharing it. Redaction can miss things.

## The transcript

Each distinct screen starts with a time in minutes and seconds (`mm:ss`).
For example, a recording of a terminal might show this.

```text
[00:00]
cheapturn --video demo.mp4

[00:14]
12 scene frames, 9 distinct screens
```

Add `--json` for `segments` with `time` in seconds, `stamp` and `text`.
The result also counts frames read (`frames`), text recognition failures (`failed_frames`)
and matches in the transcript (`redactions`).

## Cut-free screens

Missing a slide? Scene detection can skip a page that scrolls or stays still
for two minutes. Pick the times yourself to read those screens.

```bash
cheapturn --video talk.mp4 --frames-at 2:00,13:20,14:20
```

Cheapturn tries one frame at each time. Separate times with commas and use
`SS`, `MM:SS` or `HH:MM:SS`.

For a recording with chapters, try the middle of each chapter to skip title cards.

```bash
cheapturn --video talk.mp4 --chapters meta.json
```

Use a JSON file like this. The two chapter midpoints are `00:20` and `01:20`.

```json
{"duration_string":"2:00","chapters":[{"t":0,"title":"Intro"},{"t":40,"title":"Body"}]}
```

`t` is the start in seconds. Give the video length as `MM:SS` or `HH:MM:SS`
in `duration_string`. Without a usable length, cheapturn assumes the last
chapter lasts 60 seconds.

Both options need `--video` and replace scene detection. Blank and similar
screens can still drop out. Times past the end are skipped. If no frames
come back, you'll see `no frames extracted`.

In a 15:37 benchmark review ([YouTube video `vKy0154ey90`](https://www.youtube.com/watch?v=vKy0154ey90)), scene detection kept
21 frames (38,724 image tokens) and missed a 93-second scrolling summary.
Reading chapter midpoints caught it with 14 frames (25,816 image tokens).

## Tuning

To catch smaller changes and keep more screens, try these settings.

```bash
cheapturn --video screen.mp4 --scene 0.2 --max-frames 400 --dedupe 0.95
```

| Option | Default | What changes |
|---|---|---|
| `--scene <f>` | `0.25` | Lower it for smaller changes. Raise it for bigger cuts. |
| `--max-frames <n>` | `200` | Caps frames selected by scene detection. Explicit times and chapters bypass this cap. |
| `--dedupe <f>` | `0.90` | Drops screens whose recognized text is at least this similar to the last screen kept. Raise it to keep more. |

## Watch it run

<details>
<summary>Play the recording (9 seconds, repeats until you close it)</summary>

![Terminal recording of cheapshot --video, the old name of the same command, on a 40 second screen capture of a Tailscale policy note. The transcript scrolls with every IP address replaced by an IPV4 token and the owner's email by an EMAIL token, then the stats line reports 5 scene frames, 9,220 image tokens to 6,151 text tokens, 33% saved.](/tailnet-demo.gif)

</details>

This 40-second CleanShot recording at 2560×1440 shows a Tailscale policy
note listing 49 nodes, IP addresses, the owner's email and the tailnet name.
Here's the `--stats` line from that run.

```text
cheapturn: 5 scene frames, 5 distinct screens  9220 image tokens -> 6151 text tokens  (saved 3069, 33%)
```

In `--json`, `redactions` was `{"EMAIL": 4, "IPV4": 11}`. Cheapturn leaves
hostnames visible. The GIF uses the actual output with node and tailnet names
changed by hand. The original recording stays private because it shows
everything hidden in the transcript.

Dense text leaves less room for savings. Compare the 33% above with these
earlier runs. [Today's image token estimates](/use/#output) can differ.

| Recording | Frames read | Image tokens | Text tokens | Saved |
|---|---:|---:|---:|---:|
| 13 minutes, 2.9 GB, 2560×1440 | 12 | 22,128 | 1,091 | 95% |
| 51-minute public Kimi K3 webinar, 273 MB, 3776×2124 | 17 | 31,348 | 1,133 | 96% |

The webinar took 35 seconds on an M4 Pro Mac mini on 2026-11-02.
Cheapturn kept 14 distinct screens.

## Requirements

If you see `ffmpeg not found`, install ffmpeg with Homebrew.

```bash
brew install ffmpeg
```

Cheapturn checks your `PATH` first. If that fails, it tries
`/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin` and `/usr/bin` in order.

## The ffmpeg filter chain

In scene detection, `T` stands for `--scene` and `N` for `--max-frames`.
These are the ffmpeg options cheapturn uses.

```text
-an -sn -vf "fps=4,mpdecimate=hi=64*12:lo=64*5:frac=0.1,select=eq(n\,0)+gt(scene\,T),metadata=print:file=-" -fps_mode vfr -frames:v N -q:v 2 f_%05d.jpg
```

`fps=4` cuts filter work about 15-fold on a 60 fps recording. `mpdecimate`
drops static stretches. `select` keeps frame 0 and changes above `T`.
`metadata=print` sends timestamps to standard output.

`-fps_mode vfr` writes only selected frames. The default constant frame rate
filled gaps with duplicates, hit the file cap early and left later frames
using file numbers as timestamps.
