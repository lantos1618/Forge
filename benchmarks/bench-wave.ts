import { parseArgs } from "node:util"
import { WaveVolume, waveBackends, waveClock, waveGrids } from "../sdk/index.ts"
import createWave, { immersedArm } from "../examples/10-detonation-wave.ts"

const AUTO="auto", separator=",", defaultRepeats=1, warmup=8, channels=2
const highPercentile=0.95, digits=3, targetHz=120, msPerSecond=1000
const usage="npm run bench:wave -- --backend auto|cpu|metal --grids 64,96,128 --repeats 1 --beam off|flexible|rigid"
const badField="Invalid wave field", noGpuTiming="No Metal work measured"
const reactive=true, corrugated=true
const {values}=parseArgs({options:{
  backend:{type:"string",default:AUTO},
  beam:{type:"string",default:"off"},
  grids:{type:"string",default:waveGrids.join(separator)},
  repeats:{type:"string",default:String(defaultRepeats)},
}})
const requested=waveBackends.find(mode=>mode===values.backend)
if (!["off","flexible","rigid"].includes(values.beam)) throw new Error(usage)
const beam=values.beam==="off" ? undefined : immersedArm(createWave().mesh(),values.beam==="rigid")
const grids=values.grids.split(separator).map(Number)
const repeats=Number(values.repeats)
if (!requested || !Number.isSafeInteger(repeats) || repeats<1 ||
    !grids.every(nx=>waveGrids.some(value=>value===nx))) throw new Error(usage)
function round(x:number) { return Number(x.toFixed(digits)) }
function timing(times:number[]) {
  times.sort((a,b)=>a-b)
  return {mean:round(times.reduce((a,b)=>a+b,0)/times.length),p95:round(times[Math.ceil(highPercentile*times.length)-1])}
}

// Execute full trajectories with the production native entry point. The
// independent viewer benchmark includes composition, IPC, rendering and UI.
for (const nx of grids) {
  const solver=new WaveVolume(nx,reactive,corrugated,requested,beam?.parameters)
  const start=solver.snapshot()
  const gpu:number[]=[], step:number[]=[], output:number[]=[]
  const backend=solver.backend()
  for (let i=0;i<warmup;++i) solver.step()
  let peak=0, cells=0
  for (let run=0;run<repeats;++run) {
    solver.restore(start)
    for (let j=0;j<waveClock.intervals;++j) {
      const before=performance.now()
      solver.step()
      const after=performance.now()
      const field=solver.fields(), checkpoint=solver.snapshot()
      let total=0
      for (let i=0;i<field.length;i+=channels) {
        if (beam && field[i]===0 && field[i+1]===0) continue
        if (!(field[i]>0 && field[i+1]>=0 && field[i+1]<=1)) throw new Error(badField)
        peak=Math.max(peak,field[i])
        total+=field[i+1]
      }
      output.push(performance.now()-before)
      step.push(after-before)
      gpu.push(solver.lastGpuMs())
      cells=field.length/channels
      if (!Number.isFinite(peak+total) || checkpoint.byteLength!==start.byteLength) throw new Error(badField)
    }
  }
  if (backend==="metal" && !gpu.some(ms=>ms>0)) throw new Error(noGpuTiming)
  const p95=timing(output).p95
  console.log(JSON.stringify({backend,beam:values.beam,nx,cells,outputs:output.length,peak:round(peak),
    gpuMs:timing(gpu),stepMs:timing(step),withReadbackMs:timing(output),checkpointBytes:start.byteLength,
    withinLiveInterval:p95<=waveClock.intervalMs,within120Hz:p95<=msPerSecond/targetHz}))
}
