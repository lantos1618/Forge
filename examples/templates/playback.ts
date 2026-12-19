import { Axis, Mate, b, createEngine, definePlayback, PlaybackControl, runMode, u, type LiveCheckpoint } from "../../sdk/index.ts"

// A cart on a rail with a linear spring and damper anchored at the centre.
// Geometry is in millimetres. Integrate in metres, kilograms and seconds.
const stepMs=1, dt=u.ms(stepMs), mmPerMetre=1000, damping=u.NsPerM(0.012)
const railLength=100, railWidth=22, railDepth=3, cartSide=20, cartDepth=10
const slide={names:["cart"],axis:Axis.X}, liveControls=["stiffnessNPerM"] as const
const bakeControls=["durationMs"] as const
// Forge provides the timeline and transport. List optional tools here and
// group model inputs with the current frame's measurements in a named panel.
const playbackUI={
  controls:[PlaybackControl.Details, PlaybackControl.Peak, PlaybackControl.Spectrum],
  panels:[{
    title:"Cart motion",inputs:liveControls,
    readouts:[
      {field:"mm",label:"Travel",unit:"mm",digits:2},
      {field:"velocity",label:"Velocity",unit:"m/s",digits:3},
    ],
  }],
} as const
const readouts=[{field:"peakN",label:"Peak",unit:"N",digits:3}] as const
const controls=b.inputs({
  runMode,
  releaseMM:b.mm(24).range(1,32),
  stiffnessNPerM:b.count(2,1,8),
  durationMs:b.count(1200,100,5000),
})
const aluminium=b.material({
  density:u.kgPerM3(2700),youngsModulus:u.GPa(69),poissonsRatio:0.33,
  yieldStrength:u.MPa(276),friction:0,restitution:0,color:"#445C76",
})
const paint=b.material({...aluminium,color:"#11A3A0"})

export function model() {
  const rail=b.rect(railLength,railWidth).extrude(railDepth).material(aluminium)
  const cart=b.rect(cartSide,cartSide).extrude(cartDepth).material(paint).on(rail.top)
  return b.assembly({rail,cart}).resolve(parts=>[Mate.fix(parts.rail),Mate.fix(parts.cart)])
}

type State={ms:number,x:number,v:number,peakN:number}
export default function createCart() {
  const design=createEngine({controls,model})
  function live(saved?:State) {
    const mass=design.resolve().bodies.cart.mass
    let state=saved ?? {ms:0,x:u.mm(design.settings.releaseMM),v:0,peakN:0}
    function* frames() {
      while (true) {
        const {ms,x,v,peakN}=state
        yield {ms,mm:x*mmPerMetre,velocity:v,peakN}
        // Read live controls after each yield, before integrating the next step.
        const force=-design.settings.stiffnessNPerM*x-damping*v
        const velocity=v+dt*force/mass
        state={ms:ms+stepMs,x:x+dt*velocity,v:velocity,peakN:Math.max(peakN,Math.abs(force))}
      }
    }
    function checkpoint():LiveCheckpoint {
      const snapshot=state
      return {bytes:Object.keys(snapshot).length*Float64Array.BYTES_PER_ELEMENT,restore:()=>live(snapshot)}
    }
    return {slide,frames:frames(),checkpoint}
  }
  function bake() {
    const samples=[]
    for (const sample of live().frames) {
      samples.push(sample)
      if (sample.ms>=design.settings.durationMs) break
    }
    return {slide,samples}
  }
  return definePlayback(design,{live,bake,liveControls,bakeControls,readouts,playbackUI})
}
