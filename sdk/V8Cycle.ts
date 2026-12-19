import { manifold, type PipeNetwork } from "./Manifold.ts"
import { CYCLE_DEG, RAD_PER_RPM, chargeStep, crankDrive, engineGas, exhaustArea, linkage, loadReferenceRpm, valveAt,
  standardCamDeg, validateEngine, type EngineSpec } from "./EngineCycle.ts"

const {AMBIENT,INLET_K,GAS_R,GAMMA,PA_PER_BAR,MM_PER_M,MS_PER_S,STEP_DEG,STEP_RAD,
  HOLD_INTERVAL_S,DRIVE_INTERVAL_S,BREAKAWAY_NM,ignition,stroke}=engineGas
const TURN=CYCLE_DEG/2, HALF_TURN=TURN/2, BANK_INCLINATION=TURN/8
const DYNAMOMETER_OMEGA2=(loadReferenceRpm*RAD_PER_RPM)**2
const CYLINDERS=8, FIRING_INTERVAL=CYCLE_DEG/CYLINDERS
const CYLINDER_NUMBERS=Array.from({length:CYLINDERS},(_,i)=>i+1)
// A torque-limited virtual crank handle. The flywheel slips until arrested.
const GRIP_LIMIT_NM=1200, GRIP_STIFFNESS=2600, GRIP_DAMPING=16
const CHECKPOINT_BYTES=12288
const BAD_CYLINDER="Choose a cylinder numbered 1 through 8"
const BAD_CONTROL="Expected finite throttle from 0 to 1, nonnegative load and a finite grip angle"
const BAD_CYCLES="Expected a positive integer number of V8 cycles"
const NO_FRAME="Advance the V8 to a frame before saving its state"
const STALL="V8 crank stalled before completing a cycle"

export const v8StepDeg=STEP_DEG
export const v8Valve=Object.freeze({portRadiusM:0.017,stemRadiusM:0.004,liftM:0.011,discharge:0.7})
export const firingOrder=Object.freeze([1,8,4,3,6,5,7,2])
const offsets=CYLINDER_NUMBERS.map(id=>firingOrder.indexOf(id)*FIRING_INTERVAL)

export interface V8Spec extends EngineSpec {
  /** Omission selects the inexpensive atmospheric outlet preview. */
  readonly manifold?:PipeNetwork
  readonly exhaustHeadM?:never
  readonly valve:NonNullable<EngineSpec["valve"]>
}

export function bankTiltDeg(cylinder:number) {
  if (!Object.hasOwn(offsets,cylinder-1)) throw new RangeError(BAD_CYLINDER)
  return cylinder%2 ? BANK_INCLINATION : -BANK_INCLINATION
}

// Cylinder one is at intake TDC at zero. Paired cylinders differ by
// one bank angle modulo one turn and therefore meet at the same crankpin.
export function cylinderPhaseDeg(angleDeg:number,cylinder:number) {
  const offset=offsets[cylinder-1]
  if (offset===undefined) throw new RangeError(BAD_CYLINDER)
  const phase=(angleDeg-offset)%CYCLE_DEG
  return phase>0 ? phase : (phase+CYCLE_DEG)%CYCLE_DEG
}

type Grip={readonly targetDeg:number|null; readonly driveRpm?:number}
type Charge=ReturnType<typeof newCharge>
type Geometry=ReturnType<typeof kinematics>
type Grid=ReturnType<typeof manifold>
type Exchange=Pick<ReturnType<Grid["step"]>,"outletPa"|"probes"|"volumeRates">
type V8State=ReturnType<typeof initial>
export type V8Frame=ReturnType<typeof observe>
export type V8Cylinder=V8Frame["cylinders"][number]
export interface V8Checkpoint {
  readonly bytes:number
  readonly state:V8State
  readonly frame:V8Frame
  readonly air?:Float64Array
  readonly backend?:Grid["backend"]
  readonly metalBatches?:boolean
}

// Cache only the slider-crank dimensions. Gas, shaft speed, valve flux
// and elapsed time are integrated anew at each step. All cylinders share
// the same shaft inertia, counted once for the entire rotating assembly.
function kinematics(spec:V8Spec) {
  const length=TURN/STEP_DEG
  const pin=Array.from({length},(_,i)=>linkage(spec,i*STEP_DEG))
  const mid=Array.from({length},(_,i)=>linkage(spec,(i+length-0.5)*STEP_DEG).volume)
  const inertia=pin.map((_,i)=>spec.inertiaKgM2+offsets.reduce((sum,offset)=>
    sum+(pin[(i+CYCLE_DEG-offset)%TURN].inertia-spec.inertiaKgM2),0))
  // Hand motion can end between crank degrees and run through zero.
  // Keep a copy so a subsequent bore edit can still query the old volume.
  const dimensions={...spec}
  const index=(angle:number)=>angle>=0 ? angle%TURN : (angle%TURN+TURN)%TURN
  function at(angle:number) {
    const i=index(angle)
    return Number.isInteger(i) ? pin[i] : linkage(dimensions,i)
  }
  function rotating(angle:number) {
    const i=index(angle)
    return Number.isInteger(i) ? inertia[i] : dimensions.inertiaKgM2+offsets.reduce((sum,offset)=>
      sum+(at(i-offset).inertia-dimensions.inertiaKgM2),0)
  }
  return {at,rotating,mid}
}

function newCharge(spec:V8Spec,volume:number) {
  return {mass:AMBIENT*volume/(GAS_R*INLET_K),internal:AMBIENT*volume/(GAMMA-1),freshKg:0,
    firing:ignition(spec,spec.camDurationDeg ?? standardCamDeg),spark:false,
    intakeKg:0,exhaustKg:0,exhaustJetJ:0,heat:0,enthalpy:0,work:0,shaft:0}
}

function compress(c:Charge,g:Geometry,phase:number,stepDeg:number) {
  const angle=phase%TURN
  const volume=g.at(angle).volume
  const previous=stepDeg ? g.at(angle-stepDeg).volume : volume
  const mid=!stepDeg ? volume : stepDeg===STEP_DEG && Number.isInteger(angle)
    ? g.mid[angle] : g.at(angle-stepDeg/2).volume
  const compressed=c.internal*(previous/mid)**(GAMMA-1)
  return {volume,previous,mid,compressed,phase,stepDeg}
}

function advanceCharge(c:Charge,spec:V8Spec,input:ReturnType<typeof compress>,dt:number,
                       coupled?:{mass:number;energy:number;jetJ:number}) {
  const {volume,previous,mid,compressed,phase,stepDeg}=input
  const step=chargeStep(spec,c.firing,c.mass,c.freshKg,compressed,mid,phase,dt,!stepDeg,undefined,coupled,stepDeg)
  c.firing=step.firing
  c.spark=step.spark
  const end=step.halfway*(mid/volume)**(GAMMA-1)
  c.work=(c.internal-compressed)+(step.halfway-end)
  c.shaft=c.work-AMBIENT*(volume-previous)
  c.mass=step.mass
  c.freshKg=step.freshKg
  c.internal=end
  c.intakeKg=step.intakeKg
  c.exhaustKg=step.exhaustKg
  c.exhaustJetJ=step.exhaustJetJ
  c.enthalpy=step.enthalpy
  c.heat=step.heat
}

function initial(spec:V8Spec,g:Geometry,startDeg:number) {
  const omega=spec.initialRpm*RAD_PER_RPM
  // Initialize the trapped charges from their most recent intake TDC
  // using the requested starting speed. No future stroke is evaluated.
  const charges=CYLINDER_NUMBERS.map(id=>{
    const c=newCharge(spec,g.at(0).volume)
    const phase=cylinderPhaseDeg(startDeg,id)
    for (let deg=STEP_DEG;deg<=phase;deg+=STEP_DEG)
      advanceCharge(c,spec,compress(c,g,deg,STEP_DEG),STEP_RAD/omega)
    c.intakeKg=c.exhaustKg=c.exhaustJetJ=c.heat=c.enthalpy=c.work=c.shaft=0
    return c
  })
  return {charges,deg:startDeg,omega,bore:spec.boreM,ms:0,intervalMs:0,
    kinetic:g.rotating(startDeg)*omega*omega/2,
    heatJ:0,enthalpyJ:0,gasWorkJ:0,shaftWorkJ:0,loadWorkJ:0,loadTorqueNm:0,
    resizeGasJ:0,resizeKineticJ:0,grabbed:false,sliding:false,slipDeg:0,gripNm:0,gripWorkJ:0,
    manual:false,detentLossJ:0}
}

function resize(state:V8State,spec:V8Spec,old:Geometry) {
  validateEngine(spec,Math.floor(cylinderPhaseDeg(state.deg,1)))
  const g=kinematics(spec)
  for (const [i,c] of state.charges.entries()) {
    const angle=cylinderPhaseDeg(state.deg,i+1)%TURN
    const energy=c.internal*(old.at(angle).volume/g.at(angle).volume)**(GAMMA-1)
    state.resizeGasJ+=energy-c.internal
    c.internal=energy
  }
  const kinetic=g.rotating(state.deg)*state.omega**2/2
  state.resizeKineticJ+=kinetic-state.kinetic
  state.kinetic=kinetic
  state.bore=spec.boreM
  return g
}

function observe(s:V8State,g:Geometry,endDeg:number,spec:V8Spec,exchange?:Exchange) {
  const exhaustOpen=CYCLE_DEG-(spec.camDurationDeg ?? standardCamDeg)
  let torqueNm=0,massKg=0,internalJ=0,volumeM3=0,intakeKg=0,exhaustKg=0,exhaustJetJ=0,firingCylinder=0
  const cylinders=s.charges.map((c,i)=>{
    const id=i+1, angleDeg=cylinderPhaseDeg(s.deg,id)
    const k=g.at(angleDeg)
    const pressure=(GAMMA-1)*c.internal/k.volume
    const torque=(pressure-AMBIENT)*k.sweptSlope
    const spark=Number(c.spark && s.deg<endDeg)
    if (spark) firingCylinder=id
    torqueNm+=torque
    massKg+=c.mass
    internalJ+=c.internal
    volumeM3+=k.volume
    intakeKg+=c.intakeKg
    exhaustKg+=c.exhaustKg
    exhaustJetJ+=c.exhaustJetJ
    const exhaustAreaM2=angleDeg>exhaustOpen ? valveAt(spec,angleDeg-exhaustOpen).area : 0
    return {id,angleDeg,exhaustAreaM2,outletPa:exchange?.outletPa[i] ?? AMBIENT,
      stroke:stroke(angleDeg),spark,torqueNm:torque,mm:k.descent*MM_PER_M,
      velocity:k.slope*s.omega,pressureBar:pressure/PA_PER_BAR,temperatureK:pressure*k.volume/(c.mass*GAS_R),
      intakeKg:c.intakeKg,exhaustKg:c.exhaustKg,exhaustJetJ:c.exhaustJetJ,massKg:c.mass,
      volumeM3:k.volume,internalJ:c.internal}
  })
  // Scalar pressure, temperature and piston readouts refer to cylinder 1.
  // Extensive quantities and torque below refer to the whole engine.
  const {stroke:phase,mm,velocity,pressureBar,temperatureK}=cylinders[0]
  return {cylinders,ms:s.ms,intervalMs:s.intervalMs,angleDeg:s.deg,rpm:s.omega/RAD_PER_RPM,
    outletPa:cylinders[0].outletPa,tailPa:exchange?.probes,tailM3s:exchange?.volumeRates,
    stroke:phase,mm,velocity,pressureBar,temperatureK,firingCylinder,spark:Number(firingCylinder!==0),
    torqueNm,massKg,internalJ,volumeM3,intakeKg,exhaustKg,exhaustJetJ,kineticJ:s.kinetic,
    heatJ:s.heatJ,enthalpyJ:s.enthalpyJ,gasWorkJ:s.gasWorkJ,shaftWorkJ:s.shaftWorkJ,
    loadWorkJ:s.loadWorkJ,loadTorqueNm:s.loadTorqueNm,resizeGasJ:s.resizeGasJ,resizeKineticJ:s.resizeKineticJ,
    grabbed:s.grabbed,gripNm:s.gripNm,gripWorkJ:s.gripWorkJ,detentLossJ:s.detentLossJ}
}

// Estimate sealed-charge work before committing the next air step.
function gasWork(s:V8State,g:Geometry,stepDeg:number) {
  let work=0
  for (const [i,c] of s.charges.entries()) {
    const a=cylinderPhaseDeg(s.deg,i+1)%TURN
    const v0=g.at(a).volume, v1=g.at(a+stepDeg).volume
    work+=c.internal*(1-(v0/v1)**(GAMMA-1))-AMBIENT*(v1-v0)
  }
  return work
}

function crankTorque(s:V8State,g:Geometry,target:number|null) {
  if (target!==null && !s.grabbed) {
    s.sliding=s.omega*GRIP_DAMPING>GRIP_LIMIT_NM
    s.slipDeg=0
  }
  s.grabbed=target!==null
  // At a stop estimate the work required to clear the next detent.
  const gasNm=s.omega ? 0 : gasWork(s,g,STEP_DEG)/STEP_RAD
  s.gripNm=0
  if (target!==null) {
    const d=(target+s.slipDeg-s.deg)%TURN
    const error=d>HALF_TURN ? d-TURN : d<-HALF_TURN ? d+TURN : d
    const torque=!s.omega && Math.abs(error)<STEP_DEG/2 ? -gasNm :
      GRIP_STIFFNESS*error*STEP_RAD/STEP_DEG-GRIP_DAMPING*s.omega
    s.gripNm=Math.max(-GRIP_LIMIT_NM,Math.min(GRIP_LIMIT_NM,torque))
  }
  return gasNm+s.gripNm
}

function crankMotion(s:V8State,g:Geometry,inertia:number,target:number|null,driveRpm?:number) {
  const drive=target!==null && driveRpm!==undefined ? crankDrive(target,driveRpm,s.deg) : undefined
  if (target!==null) {
    if (s.manual && !drive) {
      // Switching a signed hand drive to the original forward handle.
      s.grabbed=false
      if (s.omega<0) {
        s.detentLossJ+=s.kinetic
        s.kinetic=s.omega=0
      }
    }
    s.manual=!!drive
  }
  let dt:number,stepDeg:number
  if (s.manual) {
    s.grabbed=!!drive
    s.sliding=false
    s.gripNm=0
    // A released handle carries its signed momentum into the next step.
    // Leave a stopped live shaft available to turn again in either direction.
    dt=drive?.dt ?? Math.min(DRIVE_INTERVAL_S,STEP_RAD/Math.abs(s.omega))
    const detent=Math.sign(s.omega)*STEP_DEG
    stepDeg=drive ? drive.deg-s.deg : detent*Math.min(1,Math.abs(s.omega)*dt/STEP_RAD)
    // Near a torque reversal the work to the next full degree can have
    // the opposite sign to the actual, shorter step.
    if (!drive && s.omega && s.kinetic<=GRIP_LIMIT_NM*STEP_RAD &&
        (s.kinetic+gasWork(s,g,detent)<=0 || (stepDeg!==detent && s.kinetic+gasWork(s,g,stepDeg)<=0))) {
      s.detentLossJ+=s.kinetic
      s.kinetic=s.omega=stepDeg=0
    }
    s.deg=drive?.deg ?? s.deg+stepDeg
  } else {
    const startTorque=crankTorque(s,g,target)
    const holding=!s.omega && startTorque<=BREAKAWAY_NM
    dt=holding ? HOLD_INTERVAL_S : s.omega ? STEP_RAD/s.omega : Math.sqrt(2*STEP_RAD*inertia/startTorque)
    stepDeg=holding ? 0 : STEP_DEG
    s.deg+=stepDeg
  }
  return {drive,dt,stepDeg}
}

function advance(s:V8State,spec:V8Spec,g:Geometry,grip?:Grip,grid?:Grid) {
  const load=spec.loadNm ?? 0, target=grip?.targetDeg ?? null
  if (!Number.isFinite(load) || load<0 || (target!==null && !Number.isFinite(target)))
    throw new RangeError(BAD_CONTROL)
  const inertia=g.rotating(s.deg)
  const {drive,dt,stepDeg}=crankMotion(s,g,inertia,target,grip?.driveRpm)
  // All cylinders must reach mid-volume before any valve exchanges mass.
  // One shared air step sees every curtain area, including closed valves.
  const inputs=s.charges.map((c,i)=>{
    const state=compress(c,g,cylinderPhaseDeg(s.deg,i+1),stepDeg)
    grid?.prepare(i,c.mass,state.compressed,state.mid,exhaustArea(spec,state.phase,!stepDeg,stepDeg))
    return state
  })
  const exchange=grid?.step(dt)
  let available=s.kinetic
  for (const [i,c] of s.charges.entries()) {
    advanceCharge(c,spec,inputs[i],dt,exchange && {
      mass:exchange.mass[i],energy:exchange.energy[i],jetJ:exchange.jetJ[i]})
    s.gasWorkJ+=c.work
    s.heatJ+=c.heat
    s.enthalpyJ+=c.enthalpy
    s.shaftWorkJ+=c.shaft
    available+=c.shaft
  }
  const nextI=g.rotating(s.deg), drag=load/DYNAMOMETER_OMEGA2
  const rotation=stepDeg*STEP_RAD/STEP_DEG
  if (drive) {
    // A prescribed motion is a constraint. Its reaction supplies or absorbs
    // the difference between kinetic energy, gas work and brake dissipation.
    s.omega=drive.omega
    s.kinetic=nextI*s.omega**2/2
    s.loadTorqueNm=drag*s.omega*Math.abs(s.omega)
    const brake=s.loadTorqueNm*rotation
    s.loadWorkJ+=brake
    if (rotation) {
      const work=s.kinetic-available+brake
      s.gripWorkJ+=work
      s.gripNm=work/rotation
    } else {
      s.detentLossJ+=available
      for (const [i,c] of s.charges.entries()) {
        const k=g.at(inputs[i].phase)
        s.gripNm-=((GAMMA-1)*c.internal/k.volume-AMBIENT)*k.sweptSlope
      }
    }
    s.intervalMs=dt*MS_PER_S
  } else if (rotation) {
    if (s.grabbed) {
      const applied=Math.max(-available,s.gripNm*STEP_RAD)
      if (applied>GRIP_LIMIT_NM*STEP_RAD) return false
      s.gripNm=applied/STEP_RAD
      s.gripWorkJ+=applied
      available+=applied
    } else if (available<=0) return false
    // A common quadratic brake absorbs work only on a moving shaft.
    const absorbed=-available*Math.expm1(-4*drag*Math.abs(rotation)/(inertia+nextI))
    s.loadWorkJ+=absorbed
    s.kinetic=available-absorbed
    const nextOmega=Math.sign(rotation)*Math.sqrt(2*s.kinetic/nextI)
    if (s.sliding && !nextOmega) {
      s.slipDeg=s.deg-target!
      s.sliding=false
    }
    // A coupled run uses the explicit crank interval already advanced
    // by the air. Never stretch a pressure recording to another clock.
    s.intervalMs=MS_PER_S*(grid || s.manual ? dt : 2*rotation/(s.omega+nextOmega))
    s.omega=nextOmega
    s.loadTorqueNm=drag*s.omega*Math.abs(s.omega)
  } else {
    s.loadTorqueNm=0
    s.intervalMs=dt*MS_PER_S
  }
  s.ms+=s.intervalMs
  return {exchange}
}

// The GPU owns the coupled state for a complete batch. Transfer the current
// controls and charges once per request, including in-progress burns that
// were latched before a throttle, spark or advance edit.
const MAX_BATCH_STEPS=512, MAX_BATCH_MS=1000, MIN_FAST_OMEGA=2
const SHAFT_FIELDS=4, CYLINDER_FIELDS=16, BANK_FIELDS=4
const CHARGE_END=SHAFT_FIELDS+CYLINDERS*CYLINDER_FIELDS
const BAD_BATCH="Invalid GPU V8 frame"
const FREE=0, DRIVEN=1, COAST=2, HANDLE=3, SLOW=4
type Motion={mode:typeof FREE|typeof COAST|typeof SLOW} |
  {mode:typeof DRIVEN;targetDeg:number;driveRpm:number} |
  {mode:typeof HANDLE;targetDeg:number;slipDeg:number;sliding:boolean}
function gpuMotion(s:V8State,grip?:Grip):Motion {
  if (grip?.targetDeg!=null) {
    const {targetDeg,driveRpm}=grip
    if (!Number.isFinite(targetDeg)) throw new RangeError(BAD_CONTROL)
    if (driveRpm===undefined) {
      const holding=s.grabbed && !s.manual
      return {mode:HANDLE,targetDeg,slipDeg:holding ? s.slipDeg : 0,
        sliding:holding ? s.sliding : s.omega*GRIP_DAMPING>GRIP_LIMIT_NM}
    }
    if (!Number.isFinite(driveRpm)) throw new RangeError(BAD_CONTROL)
    return {mode:DRIVEN,targetDeg,driveRpm}
  }
  if (s.manual) return {mode:COAST}
  if (s.omega>=MIN_FAST_OMEGA && Number.isInteger(s.deg)) return {mode:FREE}
  return {mode:SLOW}
}
function gpuBatch(grid:Grid,s:V8State,spec:V8Spec,motion:Motion,remainingMs:number,remainingSteps:number) {
  const cam=spec.camDurationDeg ?? standardCamDeg
  const {ignitionDeg,sparkEnabled,heatJ}=ignition(spec,cam)
  const {portRadiusM,stemRadiusM,liftM,discharge}=spec.valve
  const throttle=spec.throttle ?? 1, load=spec.loadNm ?? 0
  if (!(throttle>=0 && throttle<=1 && Number.isFinite(load) && load>=0)) throw new RangeError(BAD_CONTROL)
  const distance=motion.mode===HANDLE ? (motion.targetDeg+motion.slipDeg-s.deg)%TURN :
    motion.mode===DRIVEN ? motion.targetDeg-s.deg : 0
  const params=new Float64Array([
    spec.boreM,spec.strokeM,spec.rodM,spec.clearanceM,spec.inertiaKgM2,spec.pistonKg,spec.rodKg,cam,
    portRadiusM,stemRadiusM,liftM,discharge,throttle,load,heatJ,ignitionDeg,...offsets,+sparkEnabled,
    motion.mode,distance,motion.mode===DRIVEN ? motion.driveRpm : 0,
  ])
  const state=new Float64Array(CHARGE_END)
  state.set([cylinderPhaseDeg(s.deg,1),s.omega,s.kinetic,+(motion.mode===HANDLE && motion.sliding)])
  for (let i=0;i<CYLINDERS;++i) {
    const c=s.charges[i], f=c.firing
    state.set([c.mass,c.internal,c.freshKg,f.heatJ,f.ignitionDeg,+f.armed,+f.sparked,+f.sparkEnabled,
      f.burnDeg,+c.spark,c.intakeKg,c.exhaustKg,c.exhaustJetJ,c.heat,c.enthalpy,c.work],
      SHAFT_FIELDS+i*CYLINDER_FIELDS)
  }
  // Round towards the current time when converting the deadline to float.
  // A short batch can be extended, but advancing past the requested crossing
  // would invalidate the live checkpoint and the next control edit.
  const duration=remainingMs>0 ? Math.min(MAX_BATCH_MS,remainingMs*(1-1e-6)) : 0
  const count=duration ? Math.min(MAX_BATCH_STEPS,Math.ceil(remainingSteps)) : 1
  return grid.stepV8(params,state,duration,count)
}

// Unpack per-degree observations and accumulate reporting totals in double
// precision. No value computed here feeds a later degree within this batch.
function readGPUFrame(s:V8State,g:Geometry,load:number,motion:Motion,data:Float64Array,start:number,adaptive:boolean) {
  let p=start
  s.intervalMs=data[p++]*MS_PER_S
  s.ms+=s.intervalMs
  s.omega=data[p++]
  s.kinetic=data[p++]
  s.loadWorkJ+=data[p++]
  const stepDeg=data[p++]
  s.gripNm=data[p++]
  s.gripWorkJ+=data[p++]
  s.detentLossJ+=data[p++]
  s.deg+=stepDeg
  if (motion.mode===HANDLE) {
    if (!s.grabbed || s.manual) {
      s.slipDeg=motion.slipDeg
      s.sliding=motion.sliding
    }
    if (stepDeg && s.sliding && !s.omega) {
      s.slipDeg=s.deg-motion.targetDeg
      s.sliding=false
    }
  }
  s.manual=motion.mode===DRIVEN || motion.mode===COAST
  if (s.manual) s.sliding=false
  s.grabbed=motion.mode===DRIVEN || motion.mode===HANDLE
  if (motion.mode===DRIVEN && stepDeg) {
    // Preserve the exact user-imposed speed and final detent despite float
    // roundoff in the GPU's fractional, signed angular displacement.
    s.omega=motion.driveRpm*RAD_PER_RPM
    if (Math.abs(s.deg-motion.targetDeg)<1e-5) s.deg=motion.targetDeg
  }
  s.loadTorqueNm=load/DYNAMOMETER_OMEGA2*s.omega*Math.abs(s.omega)
  for (let i=0;i<CYLINDERS;++i) {
    const c=s.charges[i], f=c.firing
    c.mass=data[p++]
    c.internal=data[p++]
    c.freshKg=data[p++]
    f.heatJ=data[p++]
    f.ignitionDeg=data[p++]
    f.armed=!!data[p++]
    f.sparked=!!data[p++]
    f.sparkEnabled=!!data[p++]
    f.burnDeg=data[p++]
    c.spark=!!data[p++]
    c.intakeKg=data[p++]
    c.exhaustKg=data[p++]
    c.exhaustJetJ=data[p++]
    c.heat=data[p++]
    c.enthalpy=data[p++]
    c.work=data[p++]
    const a=cylinderPhaseDeg(s.deg,i+1)
    c.shaft=c.work-AMBIENT*(g.at(a).volume-g.at(a-stepDeg).volume)
    s.gasWorkJ+=c.work
    s.heatJ+=c.heat
    s.enthalpyJ+=c.enthalpy
    s.shaftWorkJ+=c.shaft
  }
  const outletPa=data.subarray(p,p+CYLINDERS)
  p+=CYLINDERS
  const n=data[p++]
  const cells=adaptive ? data[p++] : undefined
  if (cells!==undefined && (!Number.isSafeInteger(cells) || cells<1)) throw new Error(BAD_BATCH)
  if (!Number.isSafeInteger(n) || n<2 || p+n*BANK_FIELDS>data.length || !(s.intervalMs>0))
    throw new Error(BAD_BATCH)
  // Retained frames own just their two pressure and two flow traces. Neither
  // a checkpoint nor a bake needs to retain an entire native batch per step.
  const probes=[new Float64Array(n),new Float64Array(n)]
  const volumeRates=[new Float64Array(n),new Float64Array(n)]
  for (let k=0;k<n;++k) {
    probes[0][k]=data[p++]
    volumeRates[0][k]=data[p++]
    probes[1][k]=data[p++]
    volumeRates[1][k]=data[p++]
  }
  return {end:p,outletPa,probes,volumeRates,cells}
}

export function v8Steps(spec:V8Spec,startDeg=0,cycles=Infinity,grip?:Grip,saved?:V8Checkpoint) {
  validateEngine(spec,startDeg)
  if (cycles!==Infinity && (!Number.isSafeInteger(cycles) || cycles<1)) throw new RangeError(BAD_CYCLES)
  let g=kinematics(spec)
  // A rewind keeps the precision of the original run even if Auto changes.
  const network=spec.manifold
  const adaptive=network?.mesh==="adaptive"
  const useBatches=saved?.metalBatches ?? process.env.FORGE_V8_SPLIT!=="1"
  const grid=network && manifold(saved?.backend ? {...network,backend:saved.backend} : network,
    CYLINDERS,saved?.air,useBatches && (network.groupWidth ?? 1)===1 ? "v8-auto" : "auto")
  const state=saved ? structuredClone(saved.state) : initial(spec,g,startDeg)
  const coupled=(grid?.backend==="metal" || grid?.backend==="webgpu") && useBatches
  let usedBatch=coupled
  const batched=()=>usedBatch
  let targetMs=0, pending=false
  // The native grid is already at the end of the batch. Use the count
  // from the recorded degree while draining its intermediate frames.
  let pendingCells:number|undefined
  // Unhinted iterators must honor edits after any single next(). A caller
  // offering a deadline drains the iterator through the first crossing.
  function setTargetMs(ms:number) {
    if (!(ms>=0)) throw new RangeError("Expected a nonnegative V8 target time")
    targetMs=ms
  }
  let current:V8Frame|undefined
  function checkpoint():V8Checkpoint {
    if (!current) throw new Error(NO_FRAME)
    if (pending) throw new Error("Drain the requested V8 batch before saving a checkpoint")
    const air=grid?.checkpoint()
    const probes=[...current.tailPa ?? [],...current.tailM3s ?? []].reduce((sum,p)=>sum+p.byteLength,0)
    return {state:structuredClone(state),frame:structuredClone(current),air,backend:grid?.backend,
      ...(grid?.backend==="metal" && {metalBatches:coupled}),
      bytes:CHECKPOINT_BYTES+(air?.byteLength ?? 0)+probes}
  }
  function* frames() {
    const endDeg=state.deg+cycles*CYCLE_DEG
    current=saved ? structuredClone(saved.frame) : observe(state,g,endDeg,spec)
    yield current
    while (state.deg<endDeg) {
      if (spec.boreM!==state.bore) g=resize(state,spec,g)
      const motion=coupled ? gpuMotion(state,grip) : undefined
      if (grid && motion) {
        const load=spec.loadNm ?? 0
        const data=gpuBatch(grid,state,spec,motion,targetMs-state.ms,endDeg-state.deg)
        usedBatch=data.length>0
        for (let at=0;at<data.length;) {
          // A zero interval marks an attempted step that stalled. The gas has
          // already advanced for that attempt, so never submit it again.
          if (at===data.length-1 && data[at]===0) {
            current=undefined
            return
          }
          const next=readGPUFrame(state,g,load,motion,data,at,adaptive)
          at=next.end
          pending=at<data.length
          pendingCells=pending ? next.cells : undefined
          current=observe(state,g,endDeg,spec,next)
          yield current
        }
        // An empty result leaves the device untouched. One exceptionally
        // long step near zero torque can exceed its bounded audio buffer.
        // Split only that step, then try the coupled kernel again.
        if (usedBatch) continue
      }
      const next=advance(state,spec,g,grip,grid)
      if (!next) break
      current=observe(state,g,endDeg,spec,next.exchange)
      yield current
    }
    current=undefined
  }
  function adaptiveField() {
    if (!current) throw new Error(NO_FRAME)
    if (pending) throw new Error("Drain the requested V8 batch before reading its mesh")
    return grid?.adaptiveField?.()
  }
  const solver=Object.assign(frames(),{checkpoint,setTargetMs,batched,adaptiveField,backend:grid?.backend,profile:grid?.profile})
  return Object.defineProperty(solver,"cells",{enumerable:true,get:()=>pendingCells ?? grid?.cells}) as
    typeof solver & {readonly cells:number|undefined}
}

export function v8Cycle(spec:V8Spec,startDeg=0,cycles=1) {
  if (cycles===Infinity) throw new RangeError(BAD_CYCLES)
  const solver=v8Steps(spec,startDeg,cycles)
  solver.setTargetMs(Infinity)
  const frames=Array.from(solver)
  if (frames.length!==cycles*CYCLE_DEG/v8StepDeg+1) throw new RangeError(STALL)
  return frames
}
