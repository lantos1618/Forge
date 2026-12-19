import assert from "node:assert/strict"
import {execFileSync,spawnSync} from "node:child_process"
import {appendFileSync,mkdirSync,readFileSync,writeFileSync} from "node:fs"
import {release} from "node:os"
import {parseArgs} from "node:util"
import type {V8Trial} from "./bench-v8.ts"
import {dawnBackend,hardwareAdapter} from "../sdk/WebGPUAdapter.ts"

const args=["--mode","3d","--mesh","uniform","--pitch","9.83","--load","loaded",
  "--rpm","4403","--throttle","97","--brake","15","--groups","16",
  "--batch","2","--warmup","6","--repeats","24"]
const trials=6

export function metalBaseline():V8Trial[] {
  const file=new URL("results/v8-webgpu-m2-pro.jsonl",import.meta.url)
  return readFileSync(file,"utf8").trim().split("\n").map(line=>JSON.parse(line) as V8Trial)
    .filter(t=>t.results.some(r=>r.backend==="metal"))
}

function median(values:number[]) {
  const sorted=values.sort((a,b)=>a-b)
  return (sorted[trials/2-1]+sorted[trials/2])/2
}

// Reject partial windows and different solver paths before publishing a speed.
// GPU arithmetic can move a CFL boundary, so compare work within one percent.
export function summarize(runs:V8Trial[],backend:"webgpu"|"metal") {
  assert.equal(runs.length,trials,"Expected six independent trials")
  const rows=runs.map(t=>{
    assert.deepEqual([t.batchMs,t.warmup,t.repeats,t.requestedGroups],[2,6,24,16])
    const matches=t.results.filter(r=>r.backend===backend)
    assert.equal(matches.length,1,"Expected one "+backend+" measurement per trial")
    const r=matches[0],gpu=r.nativeStep
    assert.deepEqual([r.mode,r.mesh,r.pitchMm,r.load],["3d","uniform",9.83,"loaded"])
    assert.deepEqual(r.settings,{initialRpm:4403,throttlePct:97,loadNm:15})
    assert.deepEqual([r.cells,r.baseCells,r.minCells,r.maxCells],[5218,5218,5218,5218])
    assert.equal(backend==="webgpu" ? r.webgpuPath : r.metalPath,"batched")
    assert.ok(gpu && gpu.submissions>0 && gpu.v8Groups===16 && r.airCalls===0 && r.v8Calls>0)
    assert.ok(gpu.v8Dispatches && gpu.v8Dispatches>=2*gpu.substeps)
    assert.ok(Math.abs(gpu.substeps-17203)<=172 && Math.abs(r.steps-1352)<=1)
    assert.equal(r.actualCellSteps,5218*gpu.substeps)
    assert.ok(Math.abs(r.simulatedMs-48)<0.05 && Number.isFinite(r.wallMs) && r.wallMs>0)
    assert.ok(Math.abs(r.lastRpm-4863.68)<1 && r.lastOutletPa && Math.abs(r.lastOutletPa-245725)<2500)
    if (backend==="webgpu") {
      assert.ok(r.adapter && r.adapter.backend===dawnBackend)
      assert.deepEqual(hardwareAdapter(r.adapter),r.adapter)
      assert.deepEqual(r.adapter,runs[0].results.find(row=>row.backend===backend)?.adapter)
      assert.ok(r.trace && r.trace.pressureSamples===r.steps && r.trace.sourcePcmHz===48000)
      assert.ok(r.trace.sourcePcmSamples.length===2 && r.trace.sourcePcmSamples.every(n=>Math.abs(n-2304)<=2))
    }
    return {rate:r.simulatedMs/r.wallMs,ms:r.wallMs/t.repeats,gpuMs:gpu.meanMs.gpu}
  })
  const rate=median(rows.map(r=>r.rate))
  return {rate,needed:Math.max(1,1/rate),wallMs:median(rows.map(r=>r.ms)),
    gpuMs:rows.some(r=>r.gpuMs===null) ? null : median(rows.map(r=>r.gpuMs!))}
}

function benchmark() {
  const {values:{paired}}=parseArgs({options:{paired:{type:"boolean",default:false}}})
  if (paired) assert.equal(process.platform,"darwin","Pairing requires native Metal")
  const runs:V8Trial[]=[]
  const directory="build/v8-gpu"
  mkdirSync(directory,{recursive:true})
  const nvidia=spawnSync("nvidia-smi",["--query-gpu=name,driver_version","--format=csv,noheader"],{encoding:"utf8"})
  // The hardware job receives the exact verified build artifact without .git.
  const host={commit:process.env.FORGE_REVISION || execFileSync("git",["rev-parse","HEAD"],{encoding:"utf8"}).trim(),
    os:process.platform,release:release(),arch:process.arch,nvidia:nvidia.stdout?.trim() || undefined}
  for (let i=0;i<trials;i++) {
    const order=paired && i%2 ? ["--webgpu-first"] : []
    const json=execFileSync(process.execPath,["benchmarks/bench-v8.ts",...args,
      "--backend",paired ? "gpu" : "webgpu",...order],{encoding:"utf8",stdio:["ignore","pipe","inherit"]})
    const trial:V8Trial=JSON.parse(json)
    console.log("Trial",i+1,...trial.results.map(r=>r.backend+" "+r.workerRate+"×"))
    runs.push(trial)
  }
  writeFileSync(directory+"/trials.jsonl",runs.map(t=>JSON.stringify({...t,host})+"\n").join(""))
  const webgpu=summarize(runs,"webgpu")
  const metal=summarize(paired ? runs : metalBaseline(),"metal")
  const adapter=runs[0].results.find(r=>r.backend==="webgpu")!.adapter!
  const reference=paired ? "Native Metal on this Mac" : "Recorded M2 Pro Metal"
  const row=(label:string,r:typeof metal)=>[
    label,r.rate.toFixed(4)+"×",(100*r.rate/metal.rate).toFixed(1)+"%",r.needed.toFixed(2)+"×",
    r.wallMs.toFixed(2),r.gpuMs?.toFixed(2) ?? "unavailable",
  ].join(" | ")
  const names:Record<string,string>={win32:"Windows",linux:"Linux",darwin:"macOS"}
  const summary=[
    "## Full-resolution V8 on "+(names[host.os] ?? host.os)+" ("+adapter.backend+")","",
    [adapter.vendor,adapter.device,adapter.architecture,adapter.description,host.nvidia].filter(Boolean).join(" · "),"",
    "Backend | Real time | Relative to Metal | Speedup needed for 1× | Wall ms | GPU ms",
    "--- | ---: | ---: | ---: | ---: | ---:",
    row("WebGPU",webgpu),row(reference,metal),"",
    "Six trials, 5,218 uniform cells, 16 workgroups. Times are medians of trial means per 2 ms request.",
    "Includes checkpoint and audio processing. Excludes rendering, playback and startup.","",
    "Forge commit "+host.commit,"",
  ].join("\n")
  writeFileSync(directory+"/summary.md",summary)
  writeFileSync(directory+"/summary.json",JSON.stringify({host,adapter,webgpu,metal,reference},null,2)+"\n")
  if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY,summary)
  console.log(summary)
}

if (import.meta.main) benchmark()
