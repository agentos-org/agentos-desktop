import fs from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

const root = path.dirname(fileURLToPath(import.meta.url))
const [entry, label, mode, flag, extra] = process.argv.slice(2)
const viewport = { width: 900, height: 600 }
const from = [460, 300], to = [635, 340]
const dist = flag === '--dist'
const out = path.join(root, 'captures')
const report = { entry, label, mode, source: dist ? 'dist' : 'vite', viewport, frames: [], errors: [] }

async function run() {
  if (!entry || !/^[a-zA-Z0-9_./-]+\.(?:svg|html)$/.test(entry) || entry.startsWith('/') ||
      entry.split('/').includes('..') || !/^[a-zA-Z0-9-]{1,50}$/.test(label ?? '') ||
      !['still', 'frames', 'orbit'].includes(mode) || (flag !== undefined && !dist) || extra !== undefined) {
    throw Error('Usage: node capture.mjs RELATIVE_SVG_OR_HTML LABEL still|frames|orbit [--dist]')
  }
  const base = dist ? path.join(root, 'dist') : root
  const target = await fs.realpath(path.join(base, entry))
  if (!target.startsWith(base + path.sep)) throw Error('Entry must be inside the served directory')
  await fs.mkdir(out, { recursive: true })
  if (await fs.realpath(out) !== out) throw Error('Invalid capture directory')

  const { chromium } = await import('playwright')
  const { createServer, preview } = await import('vite')
  const local = { host: '127.0.0.1', port: 0, open: false }
  // Both paths use the project's Vite config, including its framework and CSS plugins.
  const config = { root, logLevel: 'error', server: { ...local, hmr: false, fs: { strict: true, allow: [root] } } }
  const server = dist
    ? await preview({ ...config, build: { outDir: 'dist' }, preview: local })
    : await createServer(config)
  let browser
  try {
    if (!dist) await server.listen()
    const origin = 'http://127.0.0.1:' + server.httpServer.address().port
    report.config = path.relative(root, server.config.configFile || root) || null
    browser = await chromium.launch({ headless: true, args: ['--enable-unsafe-swiftshader'] })
    const context = await browser.newContext({ viewport, serviceWorkers: 'block' })
    await context.route('**/*', route => {
      const url = new URL(route.request().url())
      return url.origin === origin || ['data:', 'blob:'].includes(url.protocol)
        ? route.continue() : route.abort('blockedbyclient')
    })
    const page = await context.newPage()
    page.on('pageerror', err => report.errors.push(err.message))
    page.on('response', r => { if (r.status() >= 400) report.errors.push(r.status() + ' ' + r.url()) })
    page.on('requestfailed', req => report.errors.push(req.failure()?.errorText + ' ' + req.url().slice(0, 180)))
    const start = new Date('2026-01-01T00:00:00Z')
    await page.clock.install({ time: start })
    const frozen = +start + 500
    await page.clock.pauseAt(new Date(frozen))
    // On a new document Playwright replays install and pauseAt. The real gap
    // between those calls can otherwise shift the next requestAnimationFrame.
    // Measure it on a blank document and advance only that document to a
    // fixed tick aligned to 16 ms. Restore wall time before the app starts.
    await page.goto('about:blank')
    const ticks = 512
    const gap = await page.evaluate(() => performance.now())
    if (gap < 0 || gap > ticks) throw Error('Unexpected clock offset ' + gap)
    if (gap < ticks) await page.clock.runFor(ticks - gap)
    await page.clock.setSystemTime(new Date(frozen))
    report.clock = { frozen, ticks, initialOffsetMs: gap }
    const response = await page.goto(origin + '/' + entry)
    if (!response?.ok()) throw Error('Entry did not open')

    const images = []
    let time = 0
    async function capture(tag, advance) {
      await page.clock.runFor(advance)
      time += advance
      const [wall, mono] = await page.evaluate(() => [Date.now(), performance.now()])
      if (wall !== frozen + time || mono !== ticks + time) throw Error('Clock drift at ' + tag)
      if (report.errors.length) throw Error('Browser error at ' + tag)
      const data = await page.screenshot({ timeout: 10000 })
      const frame = { file: 'captures/' + label + '-' + tag + '.png', tag, elapsedPageMs: time }
      images.push({ ...frame, data })
      report.frames.push(frame)
    }
    if (mode === 'still') {
      await capture('still', 160)
    } else if (mode === 'frames') {
      for (const [tag, ms] of [['t0150', 150], ['t0550', 400], ['t0950', 400], ['t1350', 400]]) {
        await capture(tag, ms)
      }
    } else {
      await capture('default', 150)
      await capture('pedal', 400)
      // A pointer capture can mask an occluded endpoint. Check geometry as well as real events.
      report.hitTest = await page.evaluate(({ from, to }) => {
        const canvas = document.elementFromPoint(...from)
        const end = document.elementFromPoint(...to)
        const boxes = [...document.querySelectorAll('canvas')].map(c => {
          const { x, y, width, height } = c.getBoundingClientRect()
          return { x, y, width, height }
        })
        const ok = canvas instanceof HTMLCanvasElement && canvas === end && canvas.width > 0 && canvas.height > 0
        if (ok) {
          const events = []
          window.__captureProbe = { canvas, events }
          for (const type of ['pointerdown', 'pointermove', 'pointerup', 'wheel']) {
            window.addEventListener(type, e => {
              if (!e.isTrusted || (type === 'pointermove' && !(e.buttons & 1))) return
              events.push({ type, x: e.clientX, y: e.clientY, target: e.target?.tagName,
                sameCanvas: e.target === canvas, deltaY: e.deltaY })
            }, { capture: true, passive: true })
          }
        }
        return { ok, boxes, from: canvas?.tagName, to: end?.tagName }
      }, { from, to })
      if (!report.hitTest.ok) throw Error('Drag points must hit the same visible canvas')
      await page.mouse.move(...from)
      await page.mouse.down()
      await page.mouse.move(...to, { steps: 12 })
      await page.mouse.up()
      await capture('orbit', 450)
      if (!await page.evaluate(to => document.elementFromPoint(...to) === window.__captureProbe.canvas, to)) {
        throw Error('Wheel point no longer hits the original canvas')
      }
      await page.mouse.wheel(0, -185)
      // Dispatch of wheel is asynchronous. Poll in wall time without advancing the animation.
      for (let i = 0; i < 80; i++) {
        report.events = await page.evaluate(() => window.__captureProbe.events)
        if (report.events.some(e => e.type === 'wheel')) break
        await new Promise(resolve => setTimeout(resolve, 25))
      }
      const events = report.events
      const at = (event, [x, y]) => event?.x === x && event.y === y
      if (!events.every(e => e.sameCanvas) || !/^pointerdown (pointermove )+pointerup wheel$/.test(events.map(e => e.type).join(' ')) ||
          !at(events[0], from) || !at(events.at(-2), to) || !at(events.at(-1), to) || events.at(-1).deltaY >= 0) {
        throw Error('Missing or misdirected canvas drag/wheel events')
      }
      await capture('zoom', 450)
    }
    if (report.errors.length) throw Error('Browser errors during capture')
    // Use distinct paths when both modes share a version label.
    if (images.length > 1) {
      const sheet = await browser.newPage({ viewport: { width: 1000, height: 720 }, offline: true })
      const cells = images.map(({ tag, elapsedPageMs, data }) =>
        '<figure><img width="486" height="324" src="data:image/png;base64,' + data.toString('base64') +
        '"><figcaption>' + tag + ' · ' + elapsedPageMs + ' ms</figcaption></figure>').join('')
      await sheet.setContent('<!doctype html><style>body{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin:8px;background:#18202a;color:#fff;font:15px system-ui}figure{margin:0}img{display:block}figcaption{padding:4px}</style>' + cells)
      report.sheet = 'captures/' + label + '-' + mode + '-sheet.png'
      images.push({ file: report.sheet, data: await sheet.screenshot({ timeout: 10000 }) })
    }
    report.record = 'captures/' + label + '-' + mode + '.json'
    images.push({ file: report.record, data: JSON.stringify(report, null, 2) + '\n' })
    for (const { file, data } of images) {
      const dest = path.join(root, file)
      const temp = dest + '.' + process.pid + '.tmp'
      await fs.writeFile(temp, data, { flag: 'wx' })
      await fs.rename(temp, dest)
    }
    console.log(JSON.stringify({ ...report, events: report.events?.filter(e => e.type !== 'pointermove') }))
  } finally {
    try { await browser?.close() } finally { await server.close() }
  }
}
run().catch(error => {
  console.error('CAPTURE_CHECK_FAILED ' + JSON.stringify({ ...report, message: error.message }))
  process.exitCode = 1
})
