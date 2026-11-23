---
name: demo-recording
description: Turn a mobile-app scenario into a short captioned demo video, portrait or landscape with an explanation panel and arrows, with evidence that the demonstrated feature really works. Use to record a demo of an iOS simulator app, to trim or caption a screen recording, or to prove an effect that the screen does not show (analytics events, backend writes, emails, logs) with an annotated chart or screenshot.
---

Make a **demo**: a short captioned video of one scenario, plus the **evidence** the feature needs. The video and the evidence must tell the same story, time for time.

Keep every output in a durable folder, for example `~/Movies/<demo>/`. A scratchpad folder can be cleared.

## 1. Record

1. Start the recording in the background:
   ```bash
   date '+%H:%M:%S'; xcrun simctl io <udid> recordVideo --codec h264 --force <file>.mp4
   ```
2. Wait for `Recording started` in the output. Write down the wall-clock start time from `date`.
3. Play the scenario. Write down the wall-clock time of each key action.
4. Stop with `pkill -SIGINT -f "simctl io"`. A hard kill leaves a broken file.

Video time ≈ event time − start time. Use this only to find the segment of an event. After a long idle stretch, the video clock drifts from the wall clock (160 s of video was about 175 s of wall time in one run). Place video cuts from video frames. Place chart marks from wall-clock notes and event timestamps, not from video time.

### Type into text fields

An app can keep the last value in a field (a login screen kept the previous email). The simulator keyboard can repeat a word when Maestro `inputText` types into a field that has text (`….to.to.to`). Maestro `eraseText` deletes from the cursor, which is not always at the end. Cmd shortcuts (select all) fail when the host keyboard layout is not U.S. To set a field:

1. Tap the field.
2. Press the bare `end` key.
3. Delete the old text with `delete` (with a count) and `forward_delete`.
4. Paste the value with the simulator `text` action.
5. Check the field with `assertVisible` before you submit.

## 2. Find the cuts

The simctl video has a **variable frame rate**: it writes a frame only when the screen changes. Always work from the original file. A plain `-vf scale` down-convert keeps only some frames (1426 → 153 in one test) and the result is choppy. The scripts normalize with `fps=60` before the `trim`. If `trim` comes first, a segment that starts in a still period has one frame, and `fps` stretches it to the next frame (a 3 s segment became 15 s in one test).

1. List the still periods: `ffmpeg -i <file> -vf freezedetect=n=0.003:d=1.5 -f null - 2>&1 | grep freeze`.
2. List the frame times: `ffprobe -v error -select_streams v -show_entries frame=pts_time -of csv=p=0 <file>`.
3. Make a contact sheet (`fps=1/2,scale=200:-1,tile=8x4`) to see what each moving segment shows.
4. Keep only the moving segments that tell the story. Cut the waiting parts. Time codes are the same in every file made from the original.

`ffmpeg -ss <t> -i <source>` shows wrong frames near cut points, because of the variable frame rate. In one test, a sheet seemed visible at 71.5 s, but the cut showed it at 69.4–70.0 s. To place a precise cut, sample the finished output video, for example with `-vf "select='gte(t,X)*not(mod(n,15))',scale=200:-1,tile=8x2"`. For one frame-accurate sample, seek after the input (`ffmpeg -i in.mp4 -ss T -frames:v 1 out.png`), or list the frames with `ffprobe … frame=pts_time`. A still screen has no frames, so the last frame before a gap shows for the whole gap.

## 3. Trim and caption

Pick the layout:

- **Portrait** (default): captions in a bar under the video. Good for a phone screen or a chat.
- **Landscape**: 16:9, the phone video on the left, and an explanation panel on the right with arrows to the new parts of the screen. Good for a team demo, a slide or a big screen. Use it when the user asks for horizontal, landscape, side text or arrows.

In both layouts, if a screen shows for too short a time to read (for example a sheet for 1 s), set `hold` in seconds. The script then freezes the last frame of that segment (`tpad=stop_mode=clone`).

### Portrait

Write a segment file, one segment per line, `start|end|title|subtitle[|hold]`:

```text
0|12.5|1 · Consent given|Clicking around → events arrive
61|65.6|2 · Denying consent|Consent Manager → Deny|2
```

Caption each step: a short title and one subtitle line that names the action or the result. Then run:

```bash
scripts/trim-and-caption.sh <original.mp4> <segments.txt> ~/Movies/<demo>/<name>
```

It writes `<name>-trimmed.mp4` and `<name>-captioned.mp4`. The captions go in a bar under the video, so they never cover the screen. Homebrew `ffmpeg` often has no `drawtext` (no freetype), so the script renders each caption as a PNG with ImageMagick and overlays it. `--help` shows the size, color and font settings.

### Landscape

Write a segment file, one segment per line, `start|end|title|subtitle|hold|description|arrows|source`. The subtitle holds the ticket IDs or a short tag. The description is one or two sentences on what is new:

```text
0|3|Health glimpse|MHA-181|1.5|The header shows the score and the latest scan values.|0.21:Health Score;0.29:Scan values
8.3|13.2|Open an article|MHA-242|1.5|The article shows in under a second.|0.42:Portal article|article-raw.mp4
```

1. Give each step 1 or 2 arrows, one for each new part of the screen. An arrow is `fraction:label`. The fraction is the height of the target in the phone video: 0 is the top and 1 is the bottom. Read the fraction from the frame that shows longest, usually the last frame of the segment, because `hold` freezes it. The arrow tip stops at the right edge of the video, so an arrow never covers the screen.
2. Keep each label to 2 or 3 words. If a label runs into the text column, the script stops and names it.
3. If one step comes from a second recording, put that file in `source`.
4. Run:
   ```bash
   FOOTER="<demo name>" scripts/landscape.sh <original.mp4> <segments.txt> ~/Movies/<demo>/<name>-landscape.mp4
   ```
5. Sample one frame of each step from the output and look at it. Make sure that each arrow points at its target.

The panel (text and arrows) is a transparent layer. At each change of step it fades out and the next one fades in (`fade=…:alpha=1`, `FADE=0.35` s). The phone video cuts. `--help` shows the layout, color and font settings.

Write video scripts in bash, not zsh. zsh does not word-split `$var` in loops.

## 4. Decide the evidence

- If the effect is visible on screen, the captioned video is the evidence. Go to step 6.
- If the effect is invisible (analytics events, backend writes, emails, logs, permissions), get evidence from the system where the effect lands. Do step 5.

## 5. Get the evidence

Evidence rules:

- **Over time**: show the effect over time, next to the actions. A chart with small time buckets (for example 5 s) is better than a plain list.
- **Fresh data**: make sure that the data is not cached. A cached answer once made a working feature look broken.
- **Late data**: the target system can show events late (analytics: up to about 30 s). Wait and query again before you report that an event is missing.
- **One color per actor**: when two actors share a timeline (member A and member B), give each actor its own series or color, and add a legend with a short ID.
- **Page only**: use only the browser tool's screenshot of the page. Never capture the screen or an app window. A full-screen capture once showed a `.env` file full of secrets, and an app window capture shows the session list and the transcript. If an image shows a secret, delete the file at once and tell the user.
- **Honest labels**: mark the action moments and the periods when the app was in use. Label the idle periods. An empty stretch with no use is not proof. Only a period of use with no effect (or with the effect) is proof.

For an example source, read [references/posthog.md](references/posthog.md) (analytics events in PostHog).

### Take the page screenshot

If the evidence is in a web page, use the screenshot tool of the built-in browser:

1. Set the browser viewport to the screenshot size, for example `resize_window` width 800, height 700. The screenshot is then 1:1 and the text stays readable.
2. Take the screenshot and crop it to the chart.
3. If the annotations need more room, upscale 2× with `magick <in> -filter Lanczos -resize 200% <out>`. In the delivery, say that the image is an upscale.
4. Reset the viewport with the `desktop` preset.

### Annotate a time chart

`scripts/annotate-chart.sh` marks times on any bar or time chart image.

1. Crop the chart. Find the bar pixels by color in one pixel row:
   ```bash
   scripts/annotate-chart.sh bars <chart.png> <y> <RRGGBB>
   ```
2. Match two bars to their times. Derive x = x0 + px_per_s × t.
3. Write a spec file and draw:
   ```bash
   scripts/annotate-chart.sh draw <chart.png> ~/Movies/<demo>/<name>.png <spec.txt>
   ```
   `--help` shows the spec format: `calib`, `band`, `line`, `text`.

Draw a `line` with the clock time at each action moment. Draw a `band` for each period of use. The video segments give these periods. Put a `text` label on each idle period.

Label placement:

- Put line labels inside the plot top, with style `bold,box` (white background). Labels above the plot collide with the controls of the tool (tabs, chart-type button). For a label to the left of a line, add `right`.
- Put zone labels in empty areas, never on top of bars.
- Before you deliver, look at a crop of the result and make sure that no label covers a bar or another label.

## 6. Deliver

Give the user the paths of the videos (captioned and trimmed, or landscape) and the evidence. Say in one line what the evidence proves, and what it does not.
