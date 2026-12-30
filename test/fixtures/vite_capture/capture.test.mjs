import assert from 'node:assert/strict'
import { execFile } from 'node:child_process'
import fs from 'node:fs/promises'
import path from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { promisify } from 'node:util'
import { build } from 'vite'

const exec = promisify(execFile)
const here = path.dirname(fileURLToPath(import.meta.url))

test('capture uses project plugins, preserves frame times and checks real input', async t => {
  // Keep the disposable project under the fixture so its dependencies resolve.
  const root = await fs.mkdtemp(path.join(here, 'project-'))
  t.after(() => fs.rm(root, { recursive: true, force: true }))
  const write = (name, data) => fs.writeFile(path.join(root, name), data)
  const read = name => fs.readFile(path.join(root, 'captures', name))
  const capture = (...args) => exec(process.execPath, ['capture.mjs', ...args], { cwd: root })
  await fs.copyFile(path.join(here, 'capture.mjs'), path.join(root, 'capture.mjs'))
  // Without the project plugin the canvas is only 150 pixels tall.
  await write('vite.config.ts', `
    export default {
      plugins: [{
        name: 'canvas-layout',
        transformIndexHtml(html: string) {
          return html.replace('<!--layout-->', '<style>canvas { width: 100vw; height: 100vh }</style>')
        }
      }]
    }
  `)
  await write('index.html', `<!doctype html><head><!--layout--></head><body style="margin:0">
    <canvas></canvas>
    <script>
      const ctx = document.querySelector('canvas').getContext('2d')
      function draw(t) {
        ctx.fillStyle = 'rgb(' + (t % 255) + ',0,0)'
        ctx.fillRect(0,0,300,150)
        requestAnimationFrame(draw)
      }
      requestAnimationFrame(draw)
    </script></body>`)
  await build({ root, logLevel: 'error' })
  for (const label of ['dev', 'built']) {
    const flag = label === 'built' ? ['--dist'] : []
    await capture('index.html', label, 'frames', ...flag)
    await capture('index.html', label, 'orbit', ...flag)
    const frames = JSON.parse(await read(label + '-frames.json'))
    const orbit = JSON.parse(await read(label + '-orbit.json'))
    assert.equal(orbit.config, 'vite.config.ts')
    assert.equal(orbit.source, flag.length ? 'dist' : 'vite')
    assert.deepEqual(frames.frames.map(f => f.elapsedPageMs), [150, 550, 950, 1350])
    assert.deepEqual(orbit.frames.map(f => f.elapsedPageMs), [150, 550, 1000, 1450])
    assert.deepEqual(orbit.hitTest.boxes, [{ x: 0, y: 0, width: 900, height: 600 }])
    assert.ok(orbit.events.every(e => e.sameCanvas && e.target === 'CANVAS'))
    assert.ok(orbit.events.some(e => e.type === 'pointermove'))
    assert.deepEqual(orbit.events.filter(e => e.type !== 'pointermove').map(e => e.type),
      ['pointerdown', 'pointerup', 'wheel'])
    assert.equal(orbit.events.at(-1).deltaY, -185)
    assert.deepEqual(await read(label + '-t0150.png'), await read(label + '-default.png'))
    assert.deepEqual(await read(label + '-t0550.png'), await read(label + '-pedal.png'))
    assert.notDeepEqual(await read(label + '-default.png'), await read(label + '-pedal.png'))
  }
  for (const tag of ['t0150', 't0550', 't0950', 't1350', 'default', 'pedal', 'orbit', 'zoom', 'frames-sheet', 'orbit-sheet']) {
    assert.deepEqual(await read('dev-' + tag + '.png'), await read('built-' + tag + '.png'))
  }

  const canvas = '<canvas width="900" height="600"></canvas>'
  const cases = [
    ['strip', '<canvas></canvas>', 'Drag points'],
    ['covered', canvas + `<script>window.addEventListener('pointerup', () => {
      document.querySelector('canvas').style.pointerEvents = 'none'
    })</script>`, 'Wheel point'],
    ['missing', canvas + `<script>window.addEventListener('wheel', e => e.stopImmediatePropagation(), true)</script>`, 'Missing or misdirected'],
  ]
  for (const [label, html, message] of cases) {
    await write(label + '.html', '<!doctype html>' + html)
    await assert.rejects(capture(label + '.html', label, 'orbit'),
      e => e.code === 1 && e.stderr.includes('CAPTURE_CHECK_FAILED') && e.stderr.includes(message))
    await assert.rejects(read(label + '-orbit-sheet.png'), { code: 'ENOENT' })
  }
})
