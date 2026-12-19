import { b, createEngine, PlaybackControl as Tool, definePlayback, runMode, type FieldMesh, Mate, u, type Infer, type MeshPart, type LiveCheckpoint } from "../src/index.ts"
import { burstDepth, burstDuration, burstHeat, burstRadius, burstSteps, runBurst, type BurstCheckpoint } from "../src/BurstStudy.ts"
import { aluminiumLabel, sheetAluminium, type DiaphragmMesh } from "../src/Diaphragm.ts"
import { ventRecording, ventStream, type EngineAudio } from "../src/ExhaustSound.ts"

const playbackUI={controls:[Tool.Details,Tool.Peak,Tool.Vectors,Tool.Pressure,Tool.Thermal,Tool.Audio,Tool.Spectrum]} as const

const MM=1e3, US=1e6, XYZ=3, COVER="cover", playbackScale=0.001
const radius=burstRadius*MM, depth=burstDepth*MM, wall=4, flange=radius+10
const flangeDepth=4, baseDepth=5, clampDepth=3, plugRadius=4, plugDepth=6
const tipRadius=1.3, tipDepth=2, screwCount=8, screwRadius=2.3, boltCircle=flange-5
const levels=[6,8,12], meshOptions=["216","384","864"], middle=1
const analysis="Membrane · uniform gas"
const audioLabel="Disk · filtered flow", audioTransient=true, jetNoise=false, monitorBytes=512
const maxAdvanceMs=0.025, speedScale=100, pressureScale=2e6, pascalPerBar=1e5
const pulse=["Off","On"], ON=1
const liveControls=["heatJ","spark","stress"] as const
const pascalsToMPa=1e-6
const readouts=[
  {field:"pressureBar",label:"Gas",unit:"bar abs",digits:2},
  {field:"temperatureK",label:"Temp",unit:"K",digits:0},
  {field:"maxZ",label:"Max Z",unit:"mm",digits:2,scale:MM},
  {field:"maxSpeed",label:"Max speed",unit:"m/s",digits:1},
  {field:"peakStress",label:"Peak",unit:"MPa",digits:1,scale:pascalsToMPa},
  {field:"torn",label:"Split edges",digits:0},
  {field:"sheared",label:"Rim releases",digits:0},
  {field:"openingArea",label:"Open",unit:"mm²",digits:2,scale:MM*MM},
] as const
export const controls=b.inputs({
  runMode, mesh:b.choice(meshOptions,middle), stress:b.choice(pulse,ON),
  spark:b.choice(pulse,ON),
  heatJ:b.count(burstHeat,0,burstHeat),
  durationUs:b.count(Math.round(burstDuration*US),300,600),
  thickness:b.mm(0.5).range(0.4,0.9),
})
type Settings=Infer<typeof controls>
const metal=b.material({
  density:u.kgPerM3(sheetAluminium.density),youngsModulus:u.Pa(sheetAluminium.youngsModulus),
  poissonsRatio:sheetAluminium.poissonsRatio,yieldStrength:u.Pa(sheetAluminium.yieldStress),
  friction:0.2,restitution:0.1,color:"#BDCFE2",
})
const body=b.material({...metal,color:"#435B76"})
const collar=b.material({...metal,color:"#207899"})
const electrode=b.material({...metal,color:"#E59F42"})
const ceramic=b.material({...metal,color:"#EEEAE0"})

// The cavity ends at the lower face of the free span. The clamped rim is
// represented by a fixed boundary on the FE mesh. CAD uses millimetres.
export function model({thickness}:Settings) {
  const seat=-thickness/2, floor=seat-depth
  const plug=b.circle(plugRadius)
  const bore=b.circle(radius)
  const sleeve=b.circle(radius+wall)
  const bottom=sleeve.cut(plug).extrude(baseDepth).material(body).on(floor-baseDepth)
  const liner=sleeve.cut(bore).extrude(depth-flangeDepth).material(body).on(floor)
  const rim=b.circle(flange).cut(bore)
  const shoulder=rim.extrude(flangeDepth).material(collar).on(seat-flangeDepth)
  const clamp=rim.extrude(clampDepth).material(collar).on(seat)
  const screws=Array.from({length:screwCount},(_,i)=>{
    const theta=2*Math.PI*i/screwCount
    const head=b.circle(screwRadius).at(boltCircle*Math.cos(theta),boltCircle*Math.sin(theta))
    return head.extrude(1).material(body).on(clamp.top)
  })
  const socket=plug.cut(b.circle(tipRadius)).extrude(baseDepth+plugDepth).material(ceramic).on(floor-baseDepth-plugDepth)
  const pin=b.circle(tipRadius).extrude(baseDepth+plugDepth+tipDepth).material(electrode).on(socket.bottom)
  const cover=bore.extrude(thickness).material(metal).on(seat)
  const chamber=b.assembly({bottom,liner,shoulder})
  const retainer=b.assembly({clamp,...Object.fromEntries(screws.map((part,i)=>["bolt"+(i+1),part]))})
  return b.assembly({chamber,retainer,igniter:b.assembly({socket,pin}),cover})
    .resolve(parts=>Object.values(parts).map(part=>Mate.fix(part)))
}

// Build the two skins from the displaced midsurface, then close only
// exposed boundary edges, including both banks of each split seam.
function surface({vertices,triangles:indices,velocities,stress}:DiaphragmMesh,thickness:number,mass:MeshPart["mass"],showStress:boolean) {
  const normals=new Float64Array(vertices.length)
  const boundary=new Map<number,number>()
  const n=vertices.length/XYZ
  const edge=(a:number,b:number)=>{
    if (!boundary.delete(b*n+a)) boundary.set(a*n+b,b)
  }
  for (let i=0;i<indices.length;i+=XYZ) {
    const a=indices[i], b=indices[i+1], c=indices[i+2]
    edge(a,b); edge(b,c); edge(c,a)
    const u=a*XYZ,v=b*XYZ,w=c*XYZ
    const x=vertices[v]-vertices[u],y=vertices[v+1]-vertices[u+1],z=vertices[v+2]-vertices[u+2]
    const dx=vertices[w]-vertices[u],dy=vertices[w+1]-vertices[u+1],dz=vertices[w+2]-vertices[u+2]
    for (const j of [u,v,w]) {
      normals[j]+=y*dz-z*dy; normals[j+1]+=z*dx-x*dz; normals[j+2]+=x*dy-y*dx
    }
  }
  for (let i=0;i<normals.length;i+=XYZ) {
    const length=Math.hypot(normals[i],normals[i+1],normals[i+2])
    if (!length) normals[i+2]=1
    const scale=thickness/(2*(length||1))
    for (let j=i;j<i+XYZ;j++) normals[j]*=scale
  }
  const triangles:number[]=[], edges:number[]=[], ratios:number[]=[], vectors:number[]=[]
  function point(index:number,sign:number,buffer=triangles) {
    if (showStress && buffer===triangles) ratios.push(stress[index]/metal.yieldStrength)
    for (let j=index*XYZ;j<(index+1)*XYZ;j++) buffer.push(vertices[j]+sign*normals[j])
  }
  for (let i=0;i<indices.length;i+=XYZ) {
    for (let j=0;j<XYZ;j++) point(indices[i+j],1)
    for (let j=XYZ-1;j>=0;j--) point(indices[i+j],-1)
  }
  for (const [key,b] of boundary) {
    const a=(key-b)/n
    point(a,1); point(a,-1); point(b,-1)
    point(b,-1); point(b,1); point(a,1)
    point(a,1,edges); point(b,1,edges)
    point(a,-1,edges); point(b,-1,edges)
  }
  for (let i=0;i<n;i++) {
    point(i,1,vectors)
    for (let k=0;k<XYZ;k++) vectors.push(velocities[i*XYZ+k])
  }
  const replacement:FieldMesh={path:[COVER],color:metal.color,mass,
    triangles:Float32Array.from(triangles),edges:Float32Array.from(edges),
    stressRatios:showStress ? Float32Array.from(ratios) : undefined}
  return {replacement,vectors}
}

export default function createBurstDisk() {
  const design=createEngine({controls,model})
  function inputs() {
    const {durationUs,thickness,mesh}=design.settings
    return {duration:durationUs/US,thickness:u.mm(thickness),rings:levels[mesh],
      get heat() {return design.settings.spark===ON ? design.settings.heatJ : 0}}
  }
  function frames() {return runBurst(inputs())}
  function capture(state:BurstCheckpoint,stress:boolean,audio:EngineAudio):LiveCheckpoint {
    return Object.freeze({bytes:state.bytes+monitorBytes,restore:()=>stream(true,state,stress,audio.fork())})
  }
  function stream(running:boolean,saved?:BurstCheckpoint,showStress=design.settings.stress===ON,audio=ventStream(jetNoise)) {
    const {bodies,parts}=design.resolve()
    const {mass}=bodies.cover
    // The fixed end plate is the bottom. The membrane has its own solve.
    const {bottom,liner,shoulder}=parts.chamber.parts
    const housing=b.housing(liner.mat!,{radiusMM:radius,thicknessMM:wall,lengthMM:shoulder.top-liner.bottom,
      capMM:bottom.depth,capMaterial:bottom.mat})
    const options=inputs(), solver=burstSteps(options,running,saved)
    const base=-burstDepth-options.thickness/2
    function* samples() {
      for (const {mesh,...sample} of solver) {
        // The cylindrical overlay represents the fixed chamber. Swept
        // volume is accounted for by the gas solve and the moving surface.
        const gas=[base,burstDepth,burstRadius,sample.pressureBar*pascalPerBar]
        const resolution=`${options.rings} rings · ${mesh.triangles.length/XYZ} triangles · ${mesh.vertices.length/XYZ} nodes`
        yield {...sample,analysis,resolution,gas,...surface(mesh,options.thickness,mass,showStress)}
        showStress=design.settings.stress===ON
      }
    }
    return {frames:samples(),housing,playbackScale,speedScale,pressureScale,maxAdvanceMs,audio,audioLabel,audioTransient,
      checkpoint:()=>capture(solver.checkpoint(),showStress,audio.fork())}
  }
  function bake() {
    const {frames,housing}=stream(false)
    const samples=Array.from(frames)
    return {samples,housing,playbackScale,audioLabel,audioTransient,audioScale:playbackScale,
      ...ventRecording(samples,playbackScale,jetNoise)}
  }
  const playback=definePlayback(design,{live:()=>stream(true),bake,liveControls,readouts,playbackUI})
  return Object.assign(playback,{frames,materialLabel:aluminiumLabel})
}
