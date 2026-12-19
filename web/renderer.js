// Metres and world-space pose deltas, as in sdk/viewer.ts. Each assembly
// instance keeps its mesh resident. Animation normally uploads poses only.
const add = (a,b,s=1) => a.map((x,i) => x+s*b[i])
const cross = ([a,b,c],[x,y,z]) => [b*z-c*y, c*x-a*z, a*y-b*x]
const dot = (a,b) => a[0]*b[0]+a[1]*b[1]+a[2]*b[2]
const scale = (a,s) => a.map(x=>x*s)
const unit = a => scale(a,1/Math.hypot(...a))
const clamp = (x,min,max) => Math.min(max,Math.max(x,min))
const identity = {rotation:[1,0,0,0], translation:[0,0,0]}
const key = path => path.join('/')
function decode(data) {
  if (!data) return new Float32Array()
  const bytes = Uint8Array.fromBase64 ? Uint8Array.fromBase64(data) : Uint8Array.from(atob(data), c=>c.charCodeAt(0))
  return new Float32Array(bytes.buffer)
}
function inverseRotation([w,x,y,z], p) {
  const v = [-x,-y,-z]
  return add(p, cross(v,add(cross(v,p),p,w)), 2)
}
function colors(hex) {
  return hex.match(/[0-9a-f]{2}/gi).slice(0,3).map(x=>parseInt(x,16)/255)
}

export async function viewport(canvas, onError) {
  const adapter = await navigator.gpu?.requestAdapter({powerPreference:'high-performance'})
  if (!adapter) throw Error('No WebGPU adapter found. Use a WebGPU-enabled browser with hardware acceleration.')
  const device = await adapter.requestDevice()
  device.lost.then(info => onError('GPU device lost. Refresh to reconnect. ' + info.message))
  device.addEventListener('uncapturederror', e => onError(e.error.message))
  const context = canvas.getContext('webgpu')
  const format = navigator.gpu.getPreferredCanvasFormat()
  context.configure({device, format})
  const code = await (await fetch('/viewport.wgsl')).text()
  const module = device.createShaderModule({code})
  const camera = device.createBuffer({size:80,usage:GPUBufferUsage.UNIFORM | GPUBufferUsage.COPY_DST})
  const instances = device.createBuffer({size:48*4096,usage:GPUBufferUsage.STORAGE | GPUBufferUsage.COPY_DST})
  const bindings = device.createBindGroupLayout({entries:[
    {binding:0,visibility:GPUShaderStage.VERTEX|GPUShaderStage.FRAGMENT,buffer:{type:'uniform'}},
    {binding:1,visibility:GPUShaderStage.VERTEX,buffer:{type:'read-only-storage'}},
  ]})
  const layout = device.createPipelineLayout({bindGroupLayouts:[bindings]})
  const group = device.createBindGroup({layout:bindings,entries:[
    {binding:0,resource:{buffer:camera}}, {binding:1,resource:{buffer:instances}},
  ]})
  const vertex = [{arrayStride:16,attributes:[{shaderLocation:0,offset:0,format:'float32x4'}]}]
  const blend = {color:{srcFactor:'src-alpha',dstFactor:'one-minus-src-alpha'},alpha:{srcFactor:'one',dstFactor:'one-minus-src-alpha'}}
  const pipeline = (vs,fs,lines=false,glass=false) => device.createRenderPipelineAsync({
    layout, vertex:{module,entryPoint:vs,buffers:vs==='background'?[]:vertex},
    fragment:{module,entryPoint:fs,targets:[glass?{format,blend}:{format}]},
    primitive:{topology:lines?'line-list':'triangle-list',cullMode:glass?'back':'none'},
    depthStencil:{format:'depth24plus',depthWriteEnabled:fs==='shade'&&!glass,
      depthCompare:fs==='grid'||fs==='shadeGround'?'always':'less-equal',depthBias:fs==='shade'&&!glass?2:0,
      depthBiasSlopeScale:fs==='shade'&&!glass?1:0},
    multisample:{count:4},
  })
  const [background,shadow,solid,edge,gas] = await Promise.all([
    pipeline('background','grid'), pipeline('shadow','shadeGround'), pipeline('model','shade'),
    pipeline('model','ink',true), pipeline('model','shade',false,true),
  ])
  let colorTarget, depth, parts = [], motion, sample, radius = 1, center = [0,0,0], ground = 0
  let focus = center, angle = 0.68, pitch = 0.42, zoom = 1, spacing = 0.01
  let grid = true, edges = true, field = true, pending = false
  const hidden = new Set()

  function upload(old, points, scalars) {
    const count = points.length / 3
    if (!count) { old?.buffer.destroy(); return null }
    const vertices = new Float32Array(count*4)
    for (let i=0; i<count; ++i) {
      vertices[i*4] = points[i*3]
      vertices[i*4+1] = points[i*3+1]
      vertices[i*4+2] = points[i*3+2]
      vertices[i*4+3] = scalars?.[i] ?? -1
    }
    let buffer = old?.buffer
    if (!buffer || buffer.size < vertices.byteLength) {
      buffer?.destroy()
      buffer = device.createBuffer({size:vertices.byteLength,usage:GPUBufferUsage.VERTEX | GPUBufferUsage.COPY_DST})
    }
    device.queue.writeBuffer(buffer,0,vertices)
    return {buffer,count}
  }
  function mesh(part, data) {
    part.points = decode(data.triangles)
    part.face = upload(part.face, part.points, decode(data.stressRatios))
    part.line = upload(part.line, decode(data.edges))
    part.color = [...colors(data.color),1]
  }
  function invalidate() {
    if (!pending) requestAnimationFrame(draw)
    pending = true
  }
  function fit() {
    focus = center.slice()
    zoom = 1
    invalidate()
  }
  function setScene(data, description, resetCamera=true) {
    for (const p of parts) {
      p.face?.buffer.destroy()
      p.line?.buffer.destroy()
    }
    if (resetCamera) hidden.clear()
    motion = description ?? {}
    const lo = [Infinity,Infinity,Infinity], hi = [-Infinity,-Infinity,-Infinity]
    parts = data.map(d => {
      const body = motion.bodies?.indexOf(d.path[0]) ?? -1
      const p = {key:key(d.path), body, slide:motion.names?.includes(d.path[0])}
      mesh(p,d)
      for (let i=0; i<p.points.length; ++i) {
        const axis = i%3
        lo[axis] = Math.min(lo[axis],p.points[i])
        hi[axis] = Math.max(hi[axis],p.points[i])
      }
      return p
    })
    if (parts.length > 4095) throw Error('Too many mesh parts for this viewport')
    center = scale(add(lo,hi),0.5)
    radius = Math.max(0.001, Math.hypot(...add(hi,lo,-1)) * 0.5)
    ground = lo[2]
    spacing = 10**Math.floor(Math.log10(radius/10)) *
      [1,2,5,10].find(n => n >= (radius/10) / 10**Math.floor(Math.log10(radius/10)))
    parts.push({key:'@field',body:-1, color:[1,1,1,0.56]})
    if (resetCamera) fit()
    invalidate()
  }

  // Render the central XZ cut of the solver grid or the actual moving
  // cylindrical chamber volumes. Cell order is X-fastest, then Y and Z.
  function updateField() {
    const points = [], ratios = []
    function quad(a,b,c,d,r) {
      points.push(...a,...b,...c,...c,...d,...a)
      for (let i=0;i<6;i++) ratios.push(r)
    }
    if (sample.volumeData) {
      const {shape:[nx,ny,nz],lowerMM,upperMM,pressureMax} = motion.volume
      const [x,y,z] = scale(lowerMM,0.001), [u,v,w] = scale(upperMM,0.001)
      const dx = (u-x)/nx, dz = (w-z)/nz, mid = Math.floor(ny/2), cut = y+(v-y)*(mid+0.5)/ny
      const data = decode(sample.volumeData)
      for (let k=0;k<nz;k++) for (let i=0;i<nx;i++) {
        const pressure = data[2*(i+nx*(mid+ny*k))]
        if (!pressure) continue
        const a = x+i*dx, b = z+k*dz
        quad([a,cut,b],[a+dx,cut,b],[a+dx,cut,b+dz],[a,cut,b+dz],pressure/pressureMax)
      }
    } else if (sample.gas) {
      const [base,lengthM,radiusM,pressurePa] = sample.gas
      const chambers = sample.chambers ?? [{baseM:[0,0,base],axis:[0,0,1],lengthM,radiusM,pressurePa}]
      for (const c of chambers) {
        const axis = c.axis
        const a = unit(cross(axis,Math.abs(axis[2])>0.95?[0,1,0]:[0,0,1]))
        const b = cross(axis,a)
        const rim = t => add(add(c.baseM,a,Math.cos(t)*c.radiusM),b,Math.sin(t)*c.radiusM)
        const r = c.pressurePa/(motion.pressureScale || 2e6)
        for (let i=0;i<48;i++) {
          const p = rim(i*Math.PI/24), q = rim((i+1)*Math.PI/24)
          quad(p,q,add(q,axis,c.lengthM),add(p,axis,c.lengthM),r)
        }
      }
    }
    const p = parts.at(-1)
    p.face = upload(p.face,points,ratios)
  }
  function frame(next) {
    sample = next
    for (const d of next.replacement?[next.replacement]:(next.replacements??[])) {
      const p = parts.find(p => p.key === key(d.path))
      if (p) mesh(p,d)
    }
    for (const p of parts) {
      p.pose = sample.poses?.[p.body] ?? identity
      if (p.slide) p.pose = {...identity,translation:scale(motion.axis,sample.mm*0.001)}
    }
    updateField()
    invalidate()
  }
  function basis() {
    const right = [Math.cos(angle),Math.sin(angle),0]
    const eye = [Math.sin(angle)*Math.cos(pitch),-Math.cos(angle)*Math.cos(pitch),Math.sin(pitch)]
    const up = cross(eye,right)
    const factor = zoom*Math.min(canvas.clientWidth,canvas.clientHeight)/(2.27*radius)
    return {right,up,eye,factor}
  }
  function draw() {
    pending = false
    if (!canvas.clientWidth || !canvas.clientHeight || !sample) return
    const ratio = Math.min(2,devicePixelRatio,device.limits.maxTextureDimension2D/Math.max(canvas.clientWidth,canvas.clientHeight))
    const size = [Math.round(canvas.clientWidth*ratio),Math.round(canvas.clientHeight*ratio)]
    if (!depth || canvas.width!==size[0] || canvas.height!==size[1]) {
      ;[canvas.width,canvas.height] = size
      depth?.destroy()
      colorTarget?.destroy()
      const target = {size, sampleCount:4, usage:GPUTextureUsage.RENDER_ATTACHMENT}
      depth = device.createTexture({...target, format:'depth24plus'})
      colorTarget = device.createTexture({...target, format})
    }
    const {right,up,eye,factor} = basis()
    const cell = spacing*10**Math.round(Math.log10(30/(spacing*factor)))
    device.queue.writeBuffer(camera,0,new Float32Array([
      ...right,2*factor/canvas.clientWidth,...up,2*factor/canvas.clientHeight,
      ...eye,0.1/radius,...focus,ground,cell,grid?1:0,0,0,
    ]))
    const transforms = new Float32Array(12*parts.length)
    parts.forEach((p,i) => {
      const {rotation:[w,x,y,z],translation} = p.pose ?? identity
      transforms.set([x,y,z,w,...translation,0,...p.color],12*i)
    })
    device.queue.writeBuffer(instances,0,transforms)
    const encoder = device.createCommandEncoder()
    const pass = encoder.beginRenderPass({
      colorAttachments:[{view:colorTarget.createView(),resolveTarget:context.getCurrentTexture().createView(),
        loadOp:'clear',clearValue:[1,1,1,1],storeOp:'discard'}],
      depthStencilAttachment:{view:depth.createView(),depthClearValue:1,depthLoadOp:'clear',depthStoreOp:'discard'},
    })
    pass.setBindGroup(0,group)
    pass.setPipeline(background)
    pass.draw(3)
    function batch(pipeline, buffers) {
      pass.setPipeline(pipeline)
      parts.forEach((p,i) => {
        if ((p.key==='@field') !== (pipeline===gas) || hidden.has(p.key)) return
        const item = p[buffers]
        if (!item) return
        pass.setVertexBuffer(0,item.buffer)
        pass.draw(item.count,1,0,i)
      })
    }
    if (eye[2]>0.08 && grid) batch(shadow,'face')
    batch(solid,'face')
    if (edges) batch(edge,'line')
    if (field) batch(gas,'face')
    pass.end()
    device.queue.submit([encoder.finish()])
  }
  new ResizeObserver(invalidate).observe(canvas)

  function screen(x,y) {
    const {right,up,factor} = basis()
    return add(scale(right,x/factor),up,-y/factor)
  }
  function pick(event) {
    if (!motion.fixed || event.shiftKey || event.button!==0) return
    const {eye} = basis()
    const origin = add(add(focus,eye,4*radius), screen(event.offsetX-canvas.clientWidth/2,event.offsetY-canvas.clientHeight/2))
    let nearest = Infinity, hit
    // Ray/triangle tests only on pointer down, in the part's rest frame.
    for (const p of parts) {
      if (p.body < 0 || motion.fixed[p.body] || hidden.has(p.key)) continue
      const {rotation,translation} = p.pose
      const start = inverseRotation(rotation,add(origin,translation,-1))
      const ray = inverseRotation(rotation,scale(eye,-1))
      const verts = p.points
      for (let i=0;i<verts.length;i+=9) {
        const a = Array.from(verts.subarray(i,i+3))
        const u = add(Array.from(verts.subarray(i+3,i+6)),a,-1)
        const v = add(Array.from(verts.subarray(i+6,i+9)),a,-1)
        const h = cross(ray,v), det = dot(u,h)
        if (Math.abs(det)<1e-14) continue
        const s = add(start,a,-1), b = dot(s,h)/det
        if (b<0 || b>1) continue
        const q = cross(s,u), c = dot(ray,q)/det
        if (c<0 || b+c>1) continue
        const d = dot(v,q)/det
        if (d>0 && d<nearest) {
          nearest = d
          hit = {name:motion.bodies[p.body],point:add(origin,eye,-d)}
        }
      }
    }
    return hit
  }
  let drag
  canvas.oncontextmenu = event => event.preventDefault()
  canvas.onpointerdown = e => {
    if (!sample || drag) return
    canvas.setPointerCapture(e.pointerId)
    const hit = pick(e)
    drag = {id:e.pointerId,x:e.clientX,y:e.clientY,pan:e.shiftKey||e.button!==0,hit}
    if (hit) api.grip?.(scale(hit.point,1000), hit.name)
  }
  canvas.onpointermove = e => {
    if (e.pointerId!==drag?.id) return
    const x = e.clientX-drag.x, y = e.clientY-drag.y
    drag.x = e.clientX
    drag.y = e.clientY
    if (drag.hit) {
      drag.hit.point = add(drag.hit.point,screen(x,y))
      api.grip?.(scale(drag.hit.point,1000))
    } else if (drag.pan) focus = add(focus,screen(x,y),-1)
    else {
      angle -= x*0.008
      pitch = clamp(pitch+y*0.008,-Math.PI/2,Math.PI/2)
    }
    invalidate()
  }
  canvas.onlostpointercapture = e => {
    if (e.pointerId!==drag?.id) return
    if (drag.hit) api.grip?.(null)
    drag = undefined
  }
  canvas.addEventListener('wheel', e => {
    e.preventDefault()
    const x = e.offsetX-canvas.clientWidth/2, y = e.offsetY-canvas.clientHeight/2
    const old = screen(x,y)
    zoom = clamp(zoom*Math.exp(-e.deltaY*(e.deltaMode?0.06:0.0016)),0.08,100)
    focus = add(focus,add(old,screen(x,y),-1))
    invalidate()
  }, {passive:false})
  const api = {setScene,frame,fit,show(keys,visible) {
    for (const k of keys) visible?hidden.delete(k):hidden.add(k)
    invalidate()
  }, visible:k=>!hidden.has(k), toggle(name,value) {
    if (name==='grid') grid=value
    if (name==='edges') edges=value
    if (name==='field') field=value
    invalidate()
  }, view(name) {
    ;[angle,pitch] = {iso:[0.68,0.42],front:[0,0],right:[Math.PI/2,0],top:[0,Math.PI/2]}[name]
    fit()
  }}
  return api
}
