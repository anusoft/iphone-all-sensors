---
name: recap-style
description: Create or change an animated style for the All Sensors Yearly Recap video - colours, font, motion, background, chart form. Use when the user asks for a new recap look, theme, animation or template, wants a recap that feels like something (a film, a season, a sport), or wants to preview, compare or fix recap styles.
---

# Recap style

A style is one JSON file in `iPhoneSensors/iPhoneSensors/RecapStyles/`. The app finds it by itself: no Swift and no
project file change. Read `docs/yearly-recap.md` first. It lists every field and the rules.

## Steps

1. **Turn the idea into choices.** Name the feeling in a few words, then pick one option for each field that serves it.
   Look at the existing files so the new style differs from all of them in at least three fields.
2. **Write the file** as `<next number>-<id>.json`. Give it two or three palettes that keep the same feeling.
3. **Render it** and look at every page:

   ```bash
   Scripts/recap/render.sh --style <id> --palette all --lang en,th,ar,de --shape portrait,square --out <scratch folder>
   ```

   Read the images. Check that text is easy to read, nothing is cut off, neighbouring scenes differ, and the three rings
   are three colours. German and Thai show fit problems first. Arabic must run right to left.
4. **Check the motion.** Render `--video --seconds 12` and look at frames from inside a transition, not only settled ones.
5. **Run `RecapTests`.** It fails when a contrast is too low, a font does not exist or the clip is too long or short.
6. **Show the user** the image sheet or the clip, and name what makes the style different.

## When the options are not enough

Add a case to the matching enum in `RecapStyle` (`Backdrop`, `Entrance`, `Transition`, `Chart`) and draw it in
`Views/Dashboard/RecapStage.swift`.

- Draw from `clock` or `local` time only. For variation use `RecapEase.noise(n)`, never a random number: the preview and
  the video must match, and a test checks that the same time gives the same picture.
- Use shapes, gradients and text. Materials, maps, shaders and implicit animations do not come out in the video.
- Take colours from `RecapPaint`. Keep the background quiet: at most 0.45 opacity behind text.
- Add the new value to the table in `docs/yearly-recap.md`.

## Limits

- Use sample data only. Never ask for, read or store the user's real health figures to make a style.
- Do not copy another app's artwork, wording or logo. A named brand or film is a mood to start from, not a thing to copy.
- A chart always shows the real shape of the data. Style never changes a figure or hides that data is missing.
