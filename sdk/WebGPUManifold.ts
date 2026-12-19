import {MessageChannel, receiveMessageOnPort, Worker} from "node:worker_threads"
import type {native} from "./Native.ts"
import type {WebGPUAdapter} from "./WebGPUAdapter.ts"

type Grid=InstanceType<typeof native.Manifold>
export type GridData={
  links:Int32Array; ports:Float32Array; indices:Uint32Array; cells:Float32Array
  dx:number; volume:number; density:number
}
export type Batch={
  grid?:GridData; params:Float64Array; state:Float64Array; groups:number
  durationMs:number; maxSteps:number; done:Int32Array
}
export type Result={
  adapter?:WebGPUAdapter
  cells:Float32Array; trace:Float32Array; mass:number; energy:number
  submissions:number; dispatches:number; substeps:number; gpuMs:number; waitMs:number
}

// V8 iterators are synchronous. Let Dawn run its asynchronous callbacks on
// one dedicated thread and wake the iterator once per batch, never per cell
// or crank degree. Only the active mesh stays resident in the worker.
function createBridge() {
  const {port1,port2}=new MessageChannel()
  const worker=new Worker(new URL("./WebGPUWorker.ts",import.meta.url),{
    workerData:port2,transferList:[port2],execArgv:[],
  })
  worker.on("error",error=>{
    if (bridge?.worker===worker) bridge=undefined
    console.error(error)
  })
  worker.unref()
  port1.unref()
  return {worker,port:port1,owner:undefined as symbol|undefined}
}
let bridge:ReturnType<typeof createBridge>|undefined
function dispatch(owner:symbol,grid:Grid,request:Omit<Batch,"grid"|"done">):Result {
  const channel=bridge ??= createBridge()
  const done=new Int32Array(new SharedArrayBuffer(4))
  const input:Batch={...request,done,grid:channel.owner===owner ? undefined : grid.webgpuGrid()}
  channel.owner=undefined
  channel.port.postMessage(input)
  if (Atomics.wait(done,0,0,30000)==="timed-out") {
    channel.port.close()
    void channel.worker.terminate()
    bridge=undefined
    throw new Error("Timed out waiting for the WebGPU V8 solver")
  }
  const result=receiveMessageOnPort(channel.port)?.message as Result|{error:string}|undefined
  if (!result) throw new Error("Missing WebGPU solver response")
  if ("error" in result) throw new Error(result.error)
  grid.loadWebgpu(result.cells,result.mass,result.energy)
  channel.owner=owner
  return result
}

export function withWebGPU(Base:typeof native.Manifold):typeof native.Manifold {
  return class extends Base {
    #id=Symbol()
    #groups=0
    #adapter?:WebGPUAdapter
    #stats={submissions:0,substeps:0,wallMs:0,waitMs:0,gpuMs:0,v8Dispatches:0}
    constructor(...args:ConstructorParameters<typeof Base>) {
      const enabled=args[4]==="webgpu"
      if (enabled) {
        if ((args[5] ?? 1)!==1 || args[7] || args[8] || args[2].length!==56 || args[3].length!==14)
          throw new RangeError("WebGPU requires the uniform 3D V8 mesh with eight inlets and two outlets")
        args[4]="cpu" // share the rasterizer, checkpoints and exceptional split-step path
      }
      super(...args)
      if (enabled) {
        const groups=args[6] || Number(process.env.FORGE_V8_GROUPS || 16)
        if (!Number.isInteger(groups) || groups<1 || groups>32)
          throw new RangeError("Expected 1 to 32 WebGPU workgroups")
        this.#groups=groups
      }
    }
    override backend() { return this.#groups ? "webgpu" as const : super.backend() }
    override restore(state:Float64Array) {
      if (this.#groups) this.#id=Symbol()
      super.restore(state)
    }
    override loadWebgpu(cells:Float32Array,mass:number,energy:number) {
      // Invalidate a previous upload even when called directly. A successful
      // worker reply reclaims ownership only after native validation.
      if (bridge?.owner===this.#id) bridge.owner=undefined
      super.loadWebgpu(cells,mass,energy)
    }
    override stepPacked(dt:number,charges:Float64Array) {
      if (this.#groups) this.#id=Symbol()
      return super.stepPacked(dt,charges)
    }
    override profile() {
      const p=super.profile()
      if (!this.#groups) return p
      const m=this.#stats
      return {...p,...m,adapter:this.#adapter,wallMs:m.wallMs+p.wallMs,v8Groups:this.#groups,
        v8ParallelSubmissions:this.#groups>1 ? m.submissions : 0,
        substeps:p.substeps+m.substeps,activeCellSteps:p.activeCellSteps+m.substeps*this.cells()}
    }
    override stepV8(params:Float64Array,state:Float64Array,durationMs:number,maxSteps:number) {
      if (!this.#groups) return super.stepV8(params,state,durationMs,maxSteps)
      if (params.length!==28 || state.length!==132 || !params.every(finiteFloat) ||
          !state.every(finiteFloat) || !(durationMs>=0 && durationMs<=1000) ||
          !Number.isSafeInteger(maxSteps) || maxSteps<=0 || maxSteps>512)
        throw new RangeError("Invalid WebGPU V8 batch")
      const start=performance.now()
      const r=dispatch(this.#id,this,{params,state,durationMs,maxSteps,groups:this.#groups})
      if (r.adapter) this.#adapter=Object.freeze(r.adapter)
      const m=this.#stats
      m.submissions+=r.submissions
      m.substeps+=r.substeps
      m.v8Dispatches+=r.dispatches
      m.gpuMs+=r.gpuMs
      m.waitMs+=r.waitMs
      m.wallMs+=performance.now()-start
      return Float64Array.from(r.trace)
    }
  }
}

const finiteFloat=(value:number)=>Number.isFinite(Math.fround(value))
