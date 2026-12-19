// Optional GPU integration check after building the native addon.
// Run "node web/smoke.mjs" on a machine with a hardware WebGPU adapter.
import assert from 'node:assert/strict'
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import { createInterface } from 'node:readline'
import { fileURLToPath } from 'node:url'
import { create, globals } from 'webgpu'
import { viewport } from './renderer.js'

const child = spawn(process.execPath, [fileURLToPath(new URL('./server.mjs', import.meta.url))], {
  env:{...process.env,PORT:'0'}, stdio:['ignore','pipe','inherit'],
})
const output = createInterface({input:child.stdout})
try {
  const [line] = await Promise.race([
    once(output,'line'),
    once(child,'exit').then(([code]) => { throw Error('Server exited with code '+code) }),
  ])
  const origin = line.match(/http:\/\/127\.0\.0\.1:\d+$/)?.[0]
  assert.ok(origin,'Expected a loopback server')
  await check(origin)
} finally {
  output.close()
  child.kill()
}

async function check(origin) {
  const http = globalThis.fetch
  const headers = {origin,'Content-Type':'application/json'}
  const api = origin+'/api'
  let id
  async function post(body) {
    const r = await http(api,{method:'POST',headers,body:JSON.stringify({id,...body})})
    const data = await r.json()
    assert.ok(r.ok,data.error)
    id = data.id ?? id
    return data
  }
  const denied = await http(api,{method:'POST',headers:{...headers,origin:'http://example.invalid'},body:'{}'})
  assert.equal(denied.status,403)
  assert.equal((await http(origin+'/server.mjs')).status,403)
  await assert.rejects(post({action:'open',name:'../sdk/viewer'}),/Unknown example/)

  // Keep the Dawn instance alive while any GPU objects are reachable.
  const gpu = create([])
  const adapter = await gpu.requestAdapter()
  assert.ok(adapter,'No WebGPU adapter')
  const device = await adapter.requestDevice()
  const format = gpu.getPreferredCanvasFormat()
  Object.assign(globalThis, globals, {
    devicePixelRatio:1,
    requestAnimationFrame:fn=>setImmediate(fn),
    ResizeObserver:class { observe() {} },
    fetch:path=>http(new URL(path,origin)),
  })
  Object.defineProperty(navigator,'gpu',{value:{
    gpu, adapter,
    requestAdapter:async()=>({requestDevice:async()=>device}),
    getPreferredCanvasFormat:()=>format,
  }})
  const width = 768, height = 576, bytesPerRow = width*4
  const target = device.createTexture({size:[width,height],format,
    usage:GPUTextureUsage.RENDER_ATTACHMENT|GPUTextureUsage.COPY_SRC})
  const readback = device.createBuffer({size:bytesPerRow*height,
    usage:GPUBufferUsage.COPY_DST|GPUBufferUsage.MAP_READ})
  const canvas = {
    clientWidth:width,clientHeight:height,addEventListener(){},
    getContext:()=>({configure(){},getCurrentTexture:()=>target}),
  }
  const errors = []
  const view = await viewport(canvas, error=>errors.push(error))
  const html = await (await http(origin)).text()
  const examples = Array.from(html.matchAll(/<option value="(\d\d-[\w-]+)"/g),match=>match[1])
  assert.ok(examples.length>=10)
  for (const name of examples) {
    const scene = await post({action:'open',name})
    assert.equal(scene.name,name)
    assert.equal(typeof scene.builtWithMetal,'boolean')
    assert.ok(scene.parts.length)
    view.setScene(scene.parts,scene.motion)
    view.frame(scene.motion.samples[0])
    if (scene.motion.kind==='dynamic') {
      let step = await post({action:'step',ms:scene.motion.outputIntervalMs??scene.motion.initialBatchMs??1})
      if (step.notice) {
        console.warn(step.notice)
        step = await post({action:'step',ms:2})
      }
      assert.ok(step.sample.ms>0)
      view.frame(step.sample)
    }
    await new Promise(resolve=>setImmediate(resolve))
    const encoder = device.createCommandEncoder()
    encoder.copyTextureToBuffer({texture:target},{buffer:readback,bytesPerRow},[width,height])
    device.queue.submit([encoder.finish()])
    await readback.mapAsync(GPUMapMode.READ)
    const bytes = new Uint8Array(readback.getMappedRange())
    let foreground = 0
    for (let i=0;i<bytes.length;i+=4) if (Math.min(bytes[i],bytes[i+1],bytes[i+2])<150) foreground++
    readback.unmap()
    assert.deepEqual(errors,[])
    assert.ok(foreground>1000,name+' rendered no visible geometry')
    console.log(name,'·',scene.parts.length,'parts ·',foreground,'foreground pixels')
    if (name==='09-v8') {
      const full = await post({action:'edit',values:{airPitch:2,manifoldBackend:3,airMesh:0}})
      assert.match(full.motion.samples[0].resolution,/5218 cells.*9\.83 mm.*WebGPU/)
      const advanced = await post({action:'step',ms:2})
      assert.ok(advanced.sample.ms>=2)
      assert.match(advanced.sample.resolution,/batched · WebGPU/)
      const edit = await post({action:'edit',values:{throttlePct:67}})
      assert.equal(edit.liveEdit,true)
      const reset = await post({action:'reset'})
      assert.equal(reset.motion.samples[0].ms,0)
      assert.equal(reset.controls.find(c=>c.key==='throttlePct').value,67)
    }
  }
  readback.destroy()
  target.destroy()
  device.destroy()
}
