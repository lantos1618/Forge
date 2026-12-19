// Local bridge to Forge's existing TypeScript sessions. No paths, code,
// exports or tool commands are accepted from a browser.
import { createServer } from 'node:http'
import { randomUUID } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import { gzip } from 'node:zlib'
import { promisify } from 'node:util'
import { session } from '../sdk/viewer.ts'
import { native } from '../sdk/Native.ts'
import { coilMesh } from '../sdk/CoilMesh.ts'

const compress = promisify(gzip)
const models = new Set([
  '01-loaded-arm', '02-enclosure', '03-flexure', '04-lever', '05-pneumatic',
  '06-burst-disk', '07-qev', '08-engine', '09-v8', '10-detonation-wave',
])
const files = new Map([
  ['/', ['index.html', 'text/html']], ['/style.css', ['style.css', 'text/css']],
  ['/app.js', ['app.js', 'text/javascript']], ['/renderer.js', ['renderer.js', 'text/javascript']],
  ['/viewport.wgsl', ['viewport.wgsl', 'text/plain']],
])
const sessions = new Map()
const ttl = 30 * 60_000
setInterval(() => {
  for (const [key, s] of sessions)
    if (!s.busy && Date.now() - s.last > ttl) sessions.delete(key)
}, 60_000).unref()

function parameters(controls, values) {
  const patch = Object.create(null)
  for (const [key, value] of Object.entries(values)) {
    const c = Object.hasOwn(controls, key) && controls[key]
    if (!c || key === 'runMode' || c.bake || !Number.isFinite(value) ||
        value < c.min || value > c.max || (c.options && !Number.isInteger(value)))
      throw Error('Invalid control value')
    patch[key] = value
  }
  return patch
}

function pack(array) {
  return Buffer.from(array.buffer, array.byteOffset, array.byteLength).toString('base64')
}

function mechanismFrame(s, dt) {
  const mechanism = s.engine.mechanism
  const { bodies, coils } = mechanism.description
  // Keep the native dynamics step bounded even after a long browser frame.
  let state
  const count = Math.ceil(dt / 2)
  for (let i = 0; i < count; ++i) state = mechanism.step(dt / (count * 1000), {airField:false})
  state ??= mechanism.state({airField:false})
  s.ms += dt
  const poses = bodies.map(name => state.bodies[name])
  const replacements = coils.map(coil => {
    const { path, color, triangles, edges } = coilMesh(coil, poses)
    return {path, color, triangles:pack(triangles), edges:pack(edges)}
  })
  const gas = Object.values(state.joints).find(j => j.pressure > 0)
  const spring = Object.values(state.coils)[0]
  return { ms:s.ms, poses, replacements, contacts:state.contacts.length,
    pressureBar:gas && gas.pressure / 1e5, temperatureK:gas?.temperature,
    force:spring?.force, supplying:state.quickExhaust?.supplying }
}

async function openModel(s, name, values) {
  if (!models.has(name)) throw Error('Unknown example')
  const module = await import('../examples/' + name + '.ts')
  const engine = module.default()
  const update = session(engine, module.plugins)
  const patch = parameters(engine.controls, values)
  const backends = engine.controls.manifoldBackend?.options
  const preferWebGPU = patch.manifoldBackend === undefined && backends?.includes('WebGPU')
  if (preferWebGPU) patch.manifoldBackend = backends.indexOf('WebGPU')
  let scene
  try {
    scene = await update({autoStudy:true, values:patch})
  } catch (error) {
    if (!preferWebGPU) throw error
    patch.manifoldBackend = backends.indexOf('CPU')
    scene = await update({autoStudy:true, values:patch})
    scene.notice = 'WebGPU compute unavailable. Running on CPU. ' + error.message
  }
  Object.assign(s, {name, engine, update, ms:0, controls:scene.controls,
    awaitingGPU:preferWebGPU && !scene.notice})
  if (scene.mechanism) {
    const {bodies, fixed, timeScale, quickExhaust} = scene.mechanism
    scene.motion = {bodies, fixed, supply:!!quickExhaust, live:true, kind:'dynamic',
      playbackScale:timeScale, samples:[mechanismFrame(s, 0)]}
    delete scene.mechanism
  }
  return {...scene, name, id:s.id, builtWithMetal:native.builtWithMetal}
}

function currentValues(s) {
  return Object.fromEntries(s.controls.filter(c => c.key !== 'runMode' && !c.bake).map(c => [c.key, c.value]))
}

async function request(body) {
  if (body.action === 'open') {
    const s = {id:randomUUID(), last:Date.now()}
    const scene = await openModel(s, body.name, {})
    sessions.delete(body.id)
    if (sessions.size >= 4) sessions.delete(sessions.keys().next().value)
    sessions.set(s.id, s)
    return scene
  }
  const s = sessions.get(body.id)
  if (!s) throw Error('Session expired. Reopen the example.')
  if (s.busy) throw Error('Session is busy')
  s.busy = true
  s.last = Date.now()
  try {
    if (body.action === 'reset' || body.action === 'edit') {
      const values = body.action === 'reset' ? {} : parameters(s.engine.controls, body.values)
      const changed = s.controls.filter(c => Object.hasOwn(values, c.key))
      if (changed.length && changed.every(c => c.live) && !s.engine.mechanism) {
        const scene = await s.update({solved:true, timeline:true, values})
        s.controls = scene.controls
        return scene
      }
      return await openModel(s, s.name, {...currentValues(s), ...values})
    }
    const m = s.engine.mechanism
    if (m && body.action === 'supply' && typeof body.on === 'boolean') {
      m.setSupply(body.on)
      return {sample:mechanismFrame(s, 0)}
    }
    if (m && body.action === 'grip') {
      if (body.point === null) m.release()
      else {
        if (!Array.isArray(body.point) || body.point.length !== 3 ||
            !body.point.every(x => Number.isFinite(x) && Math.abs(x) < 10_000)) throw Error('Invalid grab')
        if (m.description.bodies.includes(body.name)) m.grab(body.name, body.point)
        else m.drag(body.point)
      }
      return {}
    }
    const dt = body.ms
    if (body.action !== 'step' || !Number.isFinite(dt) || dt <= 0 || dt > 50)
      throw Error('Invalid session request')
    if (!m) {
      // The coupled GPU pipeline loads lazily. Only the default selection
      // may fall back, and only before a successful simulation step.
      try {
        const frame = await s.update({advanceMs:dt})
        s.awaitingGPU = false
        return frame
      } catch (error) {
        if (!s.awaitingGPU) throw error
        const cpu = s.engine.controls.manifoldBackend.options.indexOf('CPU')
        const scene = await openModel(s, s.name, {...currentValues(s), manifoldBackend:cpu})
        return {...scene, notice:'WebGPU compute unavailable. Running on CPU. ' + error.message}
      }
    }
    const start = performance.now()
    const sample = mechanismFrame(s, dt)
    return {sample, advancedMs:dt, solveMs:performance.now() - start}
  } finally {
    s.busy = false
  }
}

const server = createServer(async (req, res) => {
  const host = '127.0.0.1:' + server.address().port
  res.setHeader('Cache-Control', 'no-store')
  res.setHeader('Content-Security-Policy', "default-src 'self'; frame-ancestors 'none'; object-src 'none'; base-uri 'none'")
  res.setHeader('Cross-Origin-Resource-Policy', 'same-origin')
  res.setHeader('X-Content-Type-Options', 'nosniff')
  if (req.headers.host !== host) return res.writeHead(403).end()
  try {
    const asset = files.get(req.url)
    if (req.method === 'GET' && asset) {
      const content = await readFile(new URL(asset[0], import.meta.url))
      return res.writeHead(200, {'Content-Type':asset[1] + ';charset=utf-8'}).end(content)
    }
    if (req.method !== 'POST' || req.url !== '/api' || req.headers.origin !== 'http://' + host ||
        req.headers['content-type'] !== 'application/json') return res.writeHead(403).end()
    let raw = ''
    for await (const chunk of req) {
      raw += chunk
      if (raw.length > 8192) return res.writeHead(413).end()
    }
    const result = await request(JSON.parse(raw))
    let data = JSON.stringify(result)
    if (data.length > 500_000 && req.headers['accept-encoding']?.includes('gzip')) {
      data = await compress(data, {level:1})
      res.setHeader('Content-Encoding', 'gzip')
    }
    res.writeHead(200, {'Content-Type':'application/json'}).end(data)
  } catch (error) {
    res.writeHead(400, {'Content-Type':'application/json'}).end(JSON.stringify({error:error.message}))
  }
})
server.listen(Number(process.env.PORT ?? 4173), '127.0.0.1', () =>
  console.log('Forge WebGPU on http://127.0.0.1:' + server.address().port))
