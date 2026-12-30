# Vite screenshot fixture

Copy `capture.mjs` into a trusted disposable Vite project. It loads that
project's configuration and runs headless Chromium on a loopback URL.
Install Playwright in the project or a parent directory. For example, in
a temporary pnpm project with Vite already installed, run

```sh
pnpm add -D playwright@1.60.0
pnpm exec playwright install chromium
node capture.mjs index.html v1 frames
node capture.mjs index.html v1 orbit
pnpm build
node capture.mjs index.html built orbit --dist
```

Use a fresh label after each edit. The helper saves 900×600 PNGs, separate
mode-specific sheets and JSON records in `captures/`. The optional `--dist`
serves an existing build. Rebuild after editing the source.

- `still` captures an HTML or SVG entry at 160 ms.
- `frames` captures at 150, 550, 950 and 1350 ms.
- `orbit` captures at 150 and 550 ms, drags from (460, 300) to (635, 340),
  captures at 1000 ms, scrolls by −185 and captures at 1450 ms.
  The event log checks that the drag and wheel hit the same canvas.
  Inspect the frames to judge the visual response.

Failures exit nonzero and print `CAPTURE_CHECK_FAILED` with diagnostics.

## Regression test

Copy both scripts into an empty temporary directory and run the following
commands there. The test creates and removes its own sample Vite project.

```sh
npm install --no-save vite@8.4.2 playwright@1.60.0
npx playwright install chromium
node --test capture.test.mjs
```
