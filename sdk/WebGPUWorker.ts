import {readFile} from "node:fs/promises"
import {workerData,type MessagePort} from "node:worker_threads"
import {dawnBackend,hardwareAdapter} from "./WebGPUAdapter.ts"
import type {Batch,GridData,Result} from "./WebGPUManifold.ts"

const storageBytes=4096, traceBytes=128*1024*4
const resultOffset=168, peaksOffset=172
const shader=(name:string)=>readFile(new URL(`../engine/webgpu/${name}.wgsl`,import.meta.url),"utf8")

async function start() {
  const {create,globals}=await import("webgpu")
  const {GPUBufferUsage:usage,GPUMapMode,GPUShaderStage}=globals as typeof globalThis
  const gpu=create(["backend="+dawnBackend])
  const adapter=await gpu.requestAdapter({powerPreference:"high-performance"})
  if (!adapter) throw new Error("No hardware WebGPU adapter available for "+dawnBackend+". Select CPU for the V8 manifold.")
  const identity=hardwareAdapter(adapter.info)
  const timestamps=adapter.features.has("timestamp-query")
  const device=await adapter.requestDevice({requiredFeatures:timestamps ? ["timestamp-query"] : []})
  device.pushErrorScope("validation")
  const code=(await Promise.all([shader("V8"),shader("Exhaust")])).join("\n")
  const module=device.createShaderModule({code,label:"Forge V8"})
  const messages=(await module.getCompilationInfo()).messages.filter(m=>m.type==="error")
  if (messages.length) throw new Error(messages.map(m=>`line ${m.lineNum} ${m.message}`).join("\n"))
  const bindings=device.createBindGroupLayout({entries:[0,1,2,3,4,5,6].map(binding=>({
    binding,visibility:GPUShaderStage.COMPUTE,
    buffer:{type:[0,2,3].includes(binding) ? "read-only-storage" : "storage"},
  }))})
  const layout=device.createPipelineLayout({bindGroupLayouts:[bindings]})
  const pipeline=(entryPoint:string,constants?:Record<string,number>)=>
    device.createComputePipelineAsync({layout,compute:{module,entryPoint,constants}})
  const [running,controlled,sweep,refreshGrid]=await Promise.all([
    pipeline("control",{freeRunning:1}),pipeline("control"),pipeline("sweep"),pipeline("refreshGrid")])
  const error=await device.popErrorScope()
  if (error) throw new Error(error.message)

  const querySet=timestamps ? device.createQuerySet({type:"timestamp",count:2}) : undefined
  const timing=timestamps ? device.createBuffer({size:16,usage:usage.QUERY_RESOLVE|usage.COPY_SRC}) : undefined
  const timestampWrites=querySet && {querySet,beginningOfPassWriteIndex:0,endOfPassWriteIndex:1}
  const storage=(size:number)=>device.createBuffer({size,usage:usage.STORAGE|usage.COPY_DST|usage.COPY_SRC})
  const state=storage(storageBytes),trace=storage(traceBytes)
  function allocate(grid:GridData) {
    const {cells,links,ports,indices,volume,density,dx}=grid
    const size=cells.byteLength
    const count=cells.length/8
    const fields=[storage(size),storage(size)]
    const faces=storage(links.byteLength)
    const ends=storage(ports.byteLength+indices.byteLength)
    const flux=storage(count*8)
    const readback=device.createBuffer({size:storageBytes+traceBytes+size*2+flux.size+16,
      usage:usage.COPY_DST|usage.MAP_READ})
    device.queue.writeBuffer(fields[0],0,cells.buffer as ArrayBuffer)
    device.queue.writeBuffer(faces,0,links.buffer as ArrayBuffer)
    device.queue.writeBuffer(ends,0,ports.buffer as ArrayBuffer)
    device.queue.writeBuffer(ends,ports.byteLength,indices.buffer as ArrayBuffer)
    const groups=fields.map((field,i)=>device.createBindGroup({layout:bindings,
      entries:[field,fields[1-i],faces,ends,state,trace,flux].map((buffer,binding)=>({binding,resource:{buffer}}))}))
    const inletArea=Math.min(...Array.from({length:8},(_,i)=>ports[i*6+3]))
    return {fields,flux,readback,groups,size,count,volume,density,dx,inletArea,bound:0,front:0,rate:3.8/dx,
      dispose(){for (const b of [...fields,faces,ends,flux,readback]) b.destroy()}}
  }

  let current:ReturnType<typeof allocate>|undefined
  async function advance(request:Batch):Promise<Result> {
    if (request.grid) {
      current?.dispose()
      current=allocate(request.grid)
    }
    if (!current) throw new Error("Missing WebGPU V8 grid")
    const grid=current
    const {fields,flux,readback,size,count,volume,density,dx}=grid
    const {params,state:initial,durationMs,maxSteps,groups}=request
    validate(request,grid.inletArea)
    const control=params[25]===0 ? running : controlled
    const workLimit=Math.min(4096,Math.max(128,Math.floor(6000000/count)))
    const header=new Float32Array(storageBytes/4)
    header.set(params)
    header.set(initial,28)
    header.set([dx,volume,density,durationMs],160)
    new Uint32Array(header.buffer).set([maxSteps,workLimit,groups,count],164)
    header[peaksOffset]=grid.bound
    device.queue.writeBuffer(state,0,header)
    // Estimate dispatch count only. The shader chooses the CFL timestep,
    // samples both banks, and stops at a complete crank boundary.
    const stepMs=params[25]===0 ? 1000*Math.PI/(180*initial[1]) : 2
    const span=Math.min(stepMs*maxSteps,durationMs+stepMs)
    let pairs=2+Math.min(workLimit,Math.ceil(span*grid.rate*1.12))
    let encoded=0,submissions=0,gpuMs=0,waitMs=0
    const fluxAt=storageBytes+traceBytes+2*size
    for (;;) {
      const encoder=device.createCommandEncoder()
      if (!encoded) encoder.clearBuffer(flux)
      const pass=encoder.beginComputePass({timestampWrites})
      if (request.grid && !encoded) {
        // Group 1 binds the uploaded front buffer as the writable field.
        pass.setBindGroup(0,grid.groups[1])
        pass.setPipeline(refreshGrid)
        pass.dispatchWorkgroups(groups)
      }
      for (let k=0;k<pairs;k++) {
        pass.setBindGroup(0,grid.groups[(grid.front+encoded+k)&1])
        pass.setPipeline(control)
        pass.dispatchWorkgroups(1)
        pass.setPipeline(sweep)
        pass.dispatchWorkgroups(groups)
      }
      pass.end()
      if (querySet && timing) {
        encoder.resolveQuerySet(querySet,0,2,timing,0)
        encoder.copyBufferToBuffer(timing,0,readback,fluxAt+flux.size,16)
      }
      // The GPU decides how many sweeps ran. Read both possible endpoints
      // with this submission to avoid an extra CPU/GPU round trip.
      encoder.copyBufferToBuffer(state,0,readback,0,storageBytes)
      encoder.copyBufferToBuffer(trace,0,readback,storageBytes,traceBytes)
      for (const i of [0,1]) encoder.copyBufferToBuffer(fields[i],0,readback,storageBytes+traceBytes+i*size,size)
      encoder.copyBufferToBuffer(flux,0,readback,fluxAt,flux.size)
      device.queue.submit([encoder.finish()])
      const t=performance.now()
      await readback.mapAsync(GPUMapMode.READ)
      waitMs+=performance.now()-t
      encoded+=pairs
      submissions++
      try {
        const data=readback.getMappedRange()
        if (timestamps) {
          const [begin,end]=new BigUint64Array(data,fluxAt+flux.size,2)
          if (end>=begin) gpuMs+=Number(end-begin)/1e6
        }
        const [status,,words,substeps]=new Uint32Array(data,resultOffset*4,4)
        if (status===2 || encoded>70000) throw new Error("Invalid WebGPU V8 gas state or sweep limit")
        if (!status) {
          pairs=Math.max(32,Math.min(1024,encoded>>2))
          continue
        }
        if (durationMs>0 && substeps>32 && substeps<workLimit && span>0.5 && params[25]===0)
          grid.rate=substeps/Math.min(span,Math.max(stepMs,durationMs))
        grid.bound=Math.max(...new Float32Array(data,peaksOffset*4,groups))
        grid.front=(grid.front+substeps)&1
        const cells=new Float32Array(data,storageBytes+traceBytes+grid.front*size,size/4).slice()
        const records=new Float32Array(data,storageBytes,words).slice()
        const exported=new Float32Array(data,fluxAt,flux.size/4)
        let mass=0,energy=0
        for (let i=0;i<exported.length;i+=2) { mass+=exported[i]; energy+=exported[i+1] }
        return {cells,trace:records,mass:mass*volume,energy:energy*volume,adapter:request.grid ? identity : undefined,
          submissions,dispatches:encoded*2+Number(!!request.grid),substeps,gpuMs,waitMs}
      } finally { readback.unmap() }
    }
  }
  // Keep the root GPU alive for the lifetime of the device.
  return {gpu,adapter,device,advance}
}

// Match the native V8 limits before encoding any compute dispatches.
function validate({params:p,state}:Batch,inletArea:number) {
  const invalid="Invalid WebGPU V8 geometry, controls or gas state"
  if (!(p[0]>0 && p[1]>0 && p[2]>p[1]/2 && p[3]>0 && p[4]>0 && p[5]>0 && p[6]>0 &&
        p[7]>=180 && p[7]<=240 && p[8]>p[9] && p[9]>=0 && p[10]>0 && p[11]>0 && p[11]<=1 &&
        p[12]>=0 && p[12]<=1 && p[13]>=0 && p[14]>=0 && p[15]>=p[7] && p[15]<=360 &&
        (p[24]===0 || p[24]===1) && p[25]>=0 && p[25]<=4 && Number.isInteger(p[25]) &&
        state[0]>=0 && state[0]<720 && state[2]>=0 &&
        (p[25]!==0 || (Number.isInteger(state[0]) && state[1]>=2 && state[2]>0)) &&
        Math.PI*(p[8]**2-p[9]**2)*p[11]<=inletArea*(1+1e-6))) throw new RangeError(invalid)
  for (let i=0;i<8;i++) {
    const j=4+16*i
    if (!(p[16+i]>=0 && p[16+i]<720 && Number.isInteger(p[16+i]) &&
          state[j]>0 && state[j+1]>0 && state[j+2]>=0 && state[j+3]>=0)) throw new RangeError(invalid)
  }
}

let context:Awaited<ReturnType<typeof start>>|undefined
const port=workerData as MessagePort
port.on("message",async(request:Batch)=>{
  try {
    const {device,advance}=context ??= await start()
    device.pushErrorScope("validation")
    let result:Result
    try { result=await advance(request) }
    finally {
      const error=await device.popErrorScope()
      if (error) throw new Error(error.message)
    }
    port.postMessage(result,[result.cells.buffer as ArrayBuffer,result.trace.buffer as ArrayBuffer])
  } catch (error) {
    port.postMessage({error:"WebGPU V8 failed. "+(error instanceof Error ? error.message : String(error))})
  } finally {
    Atomics.store(request.done,0,1)
    Atomics.notify(request.done,0)
  }
})
