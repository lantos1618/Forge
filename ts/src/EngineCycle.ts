import { native } from "./Native.ts"

// One-degree crank-angle integration. Distances and thermodynamic state
// are SI. The explicitly suffixed readouts are for Forge's timeline.
const TURN = 360, HALF_TURN = TURN/2, POWER_END = TURN + HALF_TURN
const BAD_CYCLES = "Expected a positive integer number of engine cycles"
export const CYCLE_DEG = 2*TURN
export const RAD_PER_RPM = 2*Math.PI/60
const RAD = Math.PI/HALF_TURN
const MM_PER_M = 1e3, MS_PER_S = 1e3, PA_PER_BAR = 1e5
const AMBIENT = PA_PER_BAR, INLET_K = 298.15, GAS_R = 287.05, GAMMA = 1.4
const CP=GAMMA*GAS_R/(GAMMA-1), CRITICAL_RATIO=(2/(GAMMA+1))**(GAMMA/(GAMMA-1))
const FLOW_FACTOR=2*GAMMA/(GAMMA-1)
const THROTTLE_ANGLE=Math.PI/2
// Illustrative fuel schedule. At most 1.2 J per mg of retained fresh air
// reaches the working gas. Heat J is the requested maximum per firing.
const HEAT_PER_KG_AIR=1.2e6
export const standardCamDeg=HALF_TURN, longestCamDeg=240
const BAD_CAM="Expected a whole cam duration between 180 and 240 crank degrees"
const EARLY_SPARK="Choose a spark advance that fires after intake closing"
const BAD_THROTTLE="Expected a throttle opening from 0 to 1"
export const standardValve=Object.freeze({portRadiusM:0.0035,stemRadiusM:0.0012,liftM:0.0035,discharge:0.7})
const BAD_PORT="Expected positive valve lift, free port area and discharge coefficient up to one"
export const exhaustStartDeg=POWER_END
export const loadReferenceRpm=3200
const BURN_DURATION_DEG = 46, STEP_DEG = 1
const STEP_RAD=STEP_DEG*RAD
// Torque-limited virtual handle. Stiffness in N·m/rad, damping in N·m·s/rad.
const GRIP_LIMIT_NM=10, GRIP_STIFFNESS=20, GRIP_DAMPING=0.35
const HOLD_INTERVAL_S=1/240, BREAKAWAY_NM=0.01
const BAD_SETUP = "Expected positive engine dimensions, inertia and speed, and finite nonnegative heat"
const BAD_ANGLE = "Choose a whole crank angle between 0 and 720 degrees"
const STALL = "Crank stalled before completing a cycle"
const NO_FRAME = "Advance the crank to a frame before saving its state"
// Reserve space for scalar state, geometry and frame metadata. Count the
// variable-size native exhaust and the probe trace at their full byte size.
const CHECKPOINT_OVERHEAD = 2048
const INTAKE = "Intake", COMPRESSION = "Compression", POWER = "Expansion", EXHAUST = "Exhaust"

export interface EngineSpec {
  /** Include the 3D exhaust port and surrounding air when specified. */
  readonly exhaustHeadM?:number
  readonly camDurationDeg?:number
  readonly throttle?:number
  readonly valve?:{readonly portRadiusM:number,readonly stemRadiusM:number,readonly liftM:number,readonly discharge:number}
  readonly boreM:number
  readonly strokeM:number
  readonly rodM:number
  readonly clearanceM:number
  readonly inertiaKgM2:number
  readonly pistonKg:number
  readonly rodKg:number
  readonly initialRpm:number
  readonly loadNm?:number
  readonly sparkEnabled?:boolean
  readonly heatJ:number
  readonly advanceDeg:number
}

// One lift law drives both cam profiles, the poppets and the gas solver.
// Angle is measured from the valve opening. Slope is per crank radian.
export function camAt(maxLift:number,durationDeg:number,angleDeg:number) {
  if (angleDeg<=0 || angleDeg>=durationDeg) return {lift:0,slope:0}
  const ratio=HALF_TURN/durationDeg, phase=angleDeg*RAD*ratio
  return {lift:maxLift*Math.sin(phase)**2,slope:maxLift*ratio*Math.sin(2*phase)}
}

export function valveAt(spec:EngineSpec,angleDeg:number,throttle=1) {
  if (!(throttle>=0 && throttle<=1)) throw new RangeError(BAD_THROTTLE)
  const {portRadiusM,stemRadiusM,liftM,discharge}=spec.valve ?? standardValve
  const {lift,slope}=camAt(liftM,spec.camDurationDeg ?? standardCamDeg,angleDeg)
  const curtain=2*Math.PI*portRadiusM*lift
  const port=Math.PI*(portRadiusM**2-stemRadiusM**2)
  // Ideal butterfly in the intake. Its projected open area competes
  // with the curtain as the limiting section. No simulated idle bypass.
  const open=throttle===1 ? 1 : 1-Math.cos(throttle*THROTTLE_ANGLE)
  return {lift,slope,area:discharge*Math.min(curtain,port*open)}
}

// Isentropic orifice flux, evaluated at the critical pressure ratio once
// the throat is sonic. The upstream side changes with the pressure gradient.
function portExchange(mass:number,energy:number,volume:number,area:number,dt:number) {
  const pressure=(GAMMA-1)*energy/volume
  const outward=pressure>AMBIENT
  const upstream=outward ? pressure : AMBIENT
  const temperature=outward ? pressure*volume/(mass*GAS_R) : INLET_K
  const ratio=Math.max(CRITICAL_RATIO,Math.min(pressure,AMBIENT)/upstream)
  const flux=upstream*Math.sqrt(FLOW_FACTOR*ratio**(2/GAMMA)*(1-ratio**((GAMMA-1)/GAMMA))/(GAS_R*temperature))
  const transfer=flux*area*dt
  // At very low shaft speeds one crank degree can outlast equalisation.
  // Integrate the departing enthalpy as the remaining charge cools.
  if (outward) {
    const remaining=Math.max(1-transfer/mass,(AMBIENT/pressure)**(1/GAMMA))
    // Kinetic energy available at the throat. This is part of the
    // transported enthalpy and is only used as an acoustic diagnostic.
    const jetJ=mass*(1-remaining)*CP*temperature*(1-ratio**((GAMMA-1)/GAMMA))
    return {mass:mass*remaining,energy:energy*remaining**GAMMA,jetJ}
  }
  const h=CP*INLET_K
  const added=Math.min(transfer,Math.max(0,AMBIENT*volume/(GAMMA-1)-energy)/h)
  return {mass:mass+added,energy:energy+h*added,jetJ:0}
}

/** Exact, zero-offset slider crank. +Z is toward the head. */
export function linkage(spec:EngineSpec, angleDeg:number) {
  const phase = angleDeg % CYCLE_DEG
  const theta = (phase % TURN)*RAD
  const r = spec.strokeM/2, length = spec.rodM
  const crankX = r*Math.sin(theta), crankZ = r*Math.cos(theta)
  const reach = Math.sqrt(length*length-crankX*crankX)
  const wristZ = crankZ+reach
  const descent = r + length - wristZ
  const slope = crankX*(1+crankZ/reach)
  const area = Math.PI*spec.boreM**2/4
  const volume = area*(spec.clearanceM+descent)
  // Integrating speed squared along a uniform rod with endpoints A,B gives
  // (A·A + A·B + B·B)/3. Include the piston and crankshaft kinetic energy.
  const inertia = spec.inertiaKgM2 + spec.pistonKg*slope*slope
    + spec.rodKg*(r*r + crankX*slope + slope*slope)/3
  return { crankX, crankZ, wristZ, theta, rodAngle:-Math.asin(crankX/length),
    volume, slope, descent, inertia, sweptSlope:area*slope }
}

// A prescribed, smooth release in crank angle. No chemical rate law.
function released(heatJ:number, sinceSparkDeg:number) {
  const f = Math.max(0,Math.min(1,sinceSparkDeg/BURN_DURATION_DEG))
  return heatJ*(1-Math.cos(Math.PI*f))/2
}

function ignition(spec:EngineSpec,camDurationDeg:number) {
  const {heatJ,advanceDeg,sparkEnabled=true}=spec
  if (!(Number.isFinite(heatJ) && heatJ>=0) ||
      !(advanceDeg>=0 && advanceDeg<=HALF_TURN)) throw new RangeError(BAD_SETUP)
  const ignitionDeg=TURN-advanceDeg
  if (ignitionDeg<camDurationDeg) throw new RangeError(EARLY_SPARK)
  return {heatJ,sparkEnabled,ignitionDeg,firstSample:Math.ceil(ignitionDeg/STEP_DEG)*STEP_DEG}
}

function stroke(deg:number) {
  if (deg<HALF_TURN) return INTAKE
  if (deg<TURN) return COMPRESSION
  return deg<POWER_END ? POWER : EXHAUST
}

function speed(inertia:number, energy:number) {
  if (!(energy>0)) throw new RangeError(STALL)
  return Math.sqrt(2*energy/inertia)
}

function gripTorque(targetDeg:number,angleDeg:number,omega:number,gasNm:number) {
  const delta=(targetDeg-angleDeg)%TURN
  const offset=delta>HALF_TURN ? delta-TURN : delta<-HALF_TURN ? delta+TURN : delta
  const torque=omega===0 && Math.abs(offset)<STEP_DEG/2
    ? -gasNm : GRIP_STIFFNESS*offset*RAD-GRIP_DAMPING*omega
  return Math.min(GRIP_LIMIT_NM,Math.max(-GRIP_LIMIT_NM,torque))
}

export function engineCycle(spec:EngineSpec,startDeg=0,cycles=1) {
  if (!Number.isSafeInteger(cycles) || cycles<1) throw new RangeError(BAD_CYCLES)
  const samples=Array.from(engineSteps(spec,startDeg,cycles))
  // The complete-cycle API guarantees its integration horizon. A streaming
  // client can instead inspect the partial run up to the point of stall.
  if (samples.length!==cycles*CYCLE_DEG/STEP_DEG+1) throw new RangeError(STALL)
  return samples
}

function initialState(spec:EngineSpec,camDurationDeg:number) {
  const geometry=linkage(spec,0), omega=spec.initialRpm*RAD_PER_RPM
  return {
    deg:0, geometry, bore:spec.boreM, omega, kinetic:geometry.inertia*omega*omega/2,
    mass:AMBIENT*geometry.volume/(GAS_R*INLET_K), internal:AMBIENT*geometry.volume/(GAMMA-1),
    firing:ignition(spec,camDurationDeg), freshKg:0, ms:0, heat:0, enthalpy:0, gasWork:0, shaftWork:0,
    loadWork:0, resizeGasJ:0, resizeKineticJ:0, gripWorkJ:0, detentLossJ:0,
    grabbed:false, sliding:false, slipDeg:0, handStarted:false,
  }
}

type EngineState=ReturnType<typeof initialState> & { readonly exhaust?:Float64Array }
type Grip={readonly targetDeg:number|null}
interface EngineHistory {
  readonly resume?:EngineState
  capture?:()=>EngineState
}
type EngineFrame=ReturnType<typeof integrate> extends Generator<infer T> ? T : never
export interface EngineCheckpoint {
  readonly bytes:number
  readonly state:EngineState
  readonly frame:EngineFrame
}

// Live and recorded studies advance the same crank and gas state. Without
// a cycle count the generator stops only when the caller stops pulling.
export function engineSteps(spec:EngineSpec,startDeg=0,cycles=Infinity,grip?:Grip,saved?:EngineCheckpoint) {
  const history:EngineHistory={resume:saved?.state}
  let current:EngineFrame|undefined
  function checkpoint():EngineCheckpoint {
    if (!current) throw new Error(NO_FRAME)
    const state=history.capture?.() ?? saved!.state
    const bytes=CHECKPOINT_OVERHEAD+(state.exhaust?.byteLength ?? 0)+(current.probePa?.byteLength ?? 0)
    return {bytes,state,frame:structuredClone(current)}
  }
  function* frames() {
    if (saved) {
      current=structuredClone(saved.frame)
      yield current
    }
    for (const frame of integrate(spec,startDeg,cycles,grip,history)) {
      current=frame
      yield frame
    }
    current=undefined
  }
  return Object.assign(frames(),{checkpoint})
}

function* integrate(spec:EngineSpec,startDeg:number,cycles:number,grip:Grip|undefined,history:EngineHistory) {
  const {boreM,strokeM,rodM,clearanceM,inertiaKgM2,pistonKg,rodKg,initialRpm} = spec
  if (![boreM,strokeM,rodM,clearanceM,inertiaKgM2,pistonKg,rodKg,initialRpm].every(v=>Number.isFinite(v)&&v>0)
      || rodM<=strokeM/2) throw new RangeError(BAD_SETUP)
  if (!Number.isInteger(startDeg) || startDeg<0 || startDeg>CYCLE_DEG) throw new RangeError(BAD_ANGLE)
  const {portRadiusM,stemRadiusM,liftM,discharge}=spec.valve ?? standardValve
  if (!(Number.isFinite(portRadiusM+stemRadiusM+liftM+discharge) && portRadiusM>stemRadiusM &&
      stemRadiusM>=0 && liftM>0 && discharge>0 && discharge<=1)) throw new RangeError(BAD_PORT)

  const {camDurationDeg=standardCamDeg}=spec
  if (!Number.isInteger(camDurationDeg) || camDurationDeg<standardCamDeg || camDurationDeg>longestCamDeg)
    throw new RangeError(BAD_CAM)
  const exhaustOpen=CYCLE_DEG-camDurationDeg
  const outlet=spec.exhaustHeadM===undefined ? undefined : new native.Exhaust(portRadiusM,stemRadiusM,spec.exhaustHeadM)
  // A quadratic dynamometer load. For a fixed angular interval and
  // inertia, dE/dθ = -kω² = -2kE/I has an exact exponential decay.
  const referenceSpeed2=(loadReferenceRpm*RAD_PER_RPM)**2
  const endDeg=startDeg+cycles*CYCLE_DEG
  const saved=history.resume
  let {deg,geometry,bore,omega,kinetic,mass,internal,firing,freshKg,ms,heat,enthalpy,gasWork,shaftWork,
    loadWork,resizeGasJ,resizeKineticJ,gripWorkJ,detentLossJ,grabbed,sliding,slipDeg,handStarted}
    =saved ?? initialState(spec,camDurationDeg)
  if (saved) {
    if (!!saved.exhaust!==!!outlet) throw new RangeError(BAD_SETUP)
    if (saved.exhaust) outlet!.restore(saved.exhaust)
    // The saved frame has already been integrated, including any burn or
    // valve exchange. Start with the following interval, even during a hold.
    deg+=STEP_DEG
  }
  // The viewer asks once per delivered frame, not once per crank degree.
  // Geometry and firing are replaced as a whole at each reconfiguration.
  history.capture=()=>({
    deg,geometry,bore,omega,kinetic,mass,internal,firing,freshKg,ms,heat,enthalpy,gasWork,shaftWork,
    loadWork,resizeGasJ,resizeKineticJ,gripWorkJ,detentLossJ,grabbed,sliding,slipDeg,handStarted,
    exhaust:outlet?.checkpoint(),
  })
  for (; deg<=endDeg; deg+=STEP_DEG) {
    // Resize at fixed angle and speed. Keep the trapped charge and entropy,
    // and account for work on the charge and replacing the moving piston
    // separately from shaft work. The exhaust grid and burn stay intact.
    if (spec.boreM!==bore) {
      if (!(spec.boreM>0 && spec.pistonKg>0 && Number.isFinite(spec.boreM+spec.pistonKg)))
        throw new RangeError(BAD_SETUP)
      const resized=linkage(spec,deg-STEP_DEG)
      const gas=internal*(geometry.volume/resized.volume)**(GAMMA-1)
      const rotating=resized.inertia*omega*omega/2
      resizeGasJ+=gas-internal
      resizeKineticJ+=rotating-kinetic
      geometry=resized
      internal=gas
      kinetic=rotating
      bore=spec.boreM
    }
    const loadNm=spec.loadNm ?? 0
    if (!Number.isFinite(loadNm) || loadNm<0) throw new RangeError(BAD_SETUP)
    const drag=loadNm/referenceSpeed2
    // A grab applies torque to the flywheel. The forward-only crank can
    // come to rest. While held, continue gas exchange at a fixed angle.
    const target=deg>startDeg ? grip?.targetDeg ?? null : null
    if (target!==null && !grabbed) {
      sliding=omega*GRIP_DAMPING>GRIP_LIMIT_NM
      slipDeg=0
      handStarted=true
    }
    grabbed=target!==null
    // At rest, use the work required to traverse the next degree rather
    // than a point torque, which can underestimate compression near TDC.
    let gasNm=0
    if (omega===0 || (handStarted && !grabbed && kinetic<GRIP_LIMIT_NM*STEP_RAD)) {
      const v=linkage(spec,deg).volume
      gasNm=(internal*(1-(geometry.volume/v)**(GAMMA-1))-AMBIENT*(v-geometry.volume))/STEP_RAD
      // After hand cranking, leave the shaft available for another pull.
      // If the remaining energy cannot carry it through a full degree,
      // the forward-only stop dissipates that sub-degree remainder.
      if (omega>0 && kinetic+gasNm*STEP_RAD<=0) {
        detentLossJ+=kinetic
        omega=kinetic=0
      }
    }
    let gripNm=target===null ? 0 : gripTorque(target+slipDeg,deg-STEP_DEG,omega,gasNm)
    const startingTorque=gasNm+gripNm
    const holding=omega===0 && startingTorque<=BREAKAWAY_NM
    if (holding) deg-=STEP_DEG
    const phase = deg % CYCLE_DEG
    // Latch one ignition schedule per trapped charge. A live edit during
    // combustion can neither cut off a burn nor fire the same charge twice.
    if (!holding && phase===camDurationDeg) firing=ignition(spec,camDurationDeg)
    const {ignitionDeg,sparkEnabled,heatJ,firstSample}=firing
    let exhaustKg=0,intakeKg=0,exhaustJetJ=0
    let intervalMs=0, outletPa=AMBIENT, probePa:Float64Array|undefined
    if (deg>0) {
      const next = holding ? geometry : linkage(spec,deg)
      const dV = next.volume-geometry.volume
      const halfStep=holding ? 0 : STEP_DEG/2
      const mid = holding ? geometry.volume : linkage(spec,deg-halfStep).volume
      const compressed = internal*(geometry.volume/mid)**(GAMMA-1)
      let dt:number
      if (holding) dt=HOLD_INTERVAL_S
      else if (omega===0) dt=Math.sqrt(2*STEP_RAD*geometry.inertia/startingTorque)
      else if (grabbed) {
        // Predict the transit time with adiabatic gas work. At the last
        // braking degree the mean speed can be half the entering speed.
        const drive=internal-compressed*(mid/next.volume)**(GAMMA-1)-AMBIENT*dV
        const energy=Math.max(0,kinetic+drive+gripNm*STEP_RAD)
        dt=2*STEP_RAD/(omega+Math.sqrt(2*energy/next.inertia))
      } else dt=STEP_RAD/omega
      const exhausting=phase>exhaustOpen || phase===0
      const angle=(phase || CYCLE_DEG)-halfStep-(exhausting ? exhaustOpen : 0)
      // Let waves leave the domain even when the valve is shut.
      const exhaust=outlet?.step(dt,mass,compressed,mid,exhausting ? valveAt(spec,angle).area : 0)
      if (exhaust) {
        outletPa=exhaust.outletPa
        probePa=exhaust.probePa
      }
      let halfway=compressed
      if (phase>camDurationDeg && phase<=exhaustOpen) {
        const sinceSpark = phase-ignitionDeg
        const chargeHeat=Math.min(heatJ,HEAT_PER_KG_AIR*freshKg)
        const dQ = sparkEnabled && !holding ? released(chargeHeat,sinceSpark)-released(chargeHeat,sinceSpark-STEP_DEG) : 0
        halfway+=dQ
        heat+=dQ
      } else {
        const port=exhausting && exhaust ? exhaust :
          portExchange(mass,compressed,mid,valveAt(spec,angle,exhausting ? 1 : spec.throttle).area,dt)
        if (exhausting) {
          exhaustKg=mass-port.mass
          exhaustJetJ=port.jetJ
        } else {
          // Track this intake's fresh charge separately from residual gas.
          // Backflow during late closing removes a well-mixed fraction.
          if (!holding && phase===STEP_DEG) freshKg=0
          intakeKg=port.mass-mass
          freshKg=intakeKg>=0 ? freshKg+intakeKg : freshKg*port.mass/mass
        }
        mass=port.mass
        halfway=port.energy
        enthalpy+=halfway-compressed
      }
      const end=halfway*(mid/next.volume)**(GAMMA-1)
      const work=(internal-compressed)+(halfway-end)
      internal=end
      gasWork+=work
      const transfer=work-AMBIENT*dV
      shaftWork+=transfer
      let available=kinetic+transfer
      if (target!==null && !holding) {
        // Limit braking work in the last degree to the available energy.
        const stop=available+gripNm*STEP_RAD<BREAKAWAY_NM*STEP_RAD && available<=GRIP_LIMIT_NM*STEP_RAD
        const manualWork=stop ? -available : gripNm*STEP_RAD
        if (manualWork>GRIP_LIMIT_NM*STEP_RAD) return
        gripNm=manualWork/STEP_RAD
        gripWorkJ+=manualWork
        available+=manualWork
      } else if (!holding && available<=0 && deg>startDeg) return
      const absorbed=-available*Math.expm1(-4*drag*STEP_RAD/(geometry.inertia+next.inertia))
      loadWork+=absorbed
      kinetic=available-absorbed
      const nextOmega=kinetic===0 ? 0 : speed(next.inertia,kinetic)
      // A spinning wheel slips through the handle until it stops. Pick up
      // at the new contact angle so the first small drag can move it.
      if (target!==null && sliding && nextOmega===0) {
        slipDeg=deg-target
        sliding=false
      }
      intervalMs=grabbed || omega===0 ? MS_PER_S*dt
        : MS_PER_S*STEP_RAD*(1/omega+1/nextOmega)/2
      ms+=intervalMs
      omega=nextOmega
      geometry=next
    }
    // Integrate up to the scrubbed state first. Do not restart the engine
    // at the configured RPM partway through a stroke.
    if (deg<startDeg) continue
    if (deg===startDeg) ms=heat=enthalpy=gasWork=shaftWork=loadWork=0
    const pressure=(GAMMA-1)*internal/geometry.volume
    yield {
      ms, angleDeg:deg, stroke:stroke(phase), rpm:omega/RAD_PER_RPM,
      ...(outlet && {outletPa,intervalMs:deg===startDeg ? 0 : intervalMs,probePa:deg===startDeg ? undefined : probePa}),
      spark:Number(!holding && sparkEnabled && deg<endDeg && phase===firstSample), exhaustKg:deg===startDeg ? 0 : exhaustKg,
      intakeKg:deg===startDeg ? 0 : intakeKg,
      exhaustJetJ:deg===startDeg ? 0 : exhaustJetJ,
      pressureBar:pressure/PA_PER_BAR, temperatureK:pressure*geometry.volume/(mass*GAS_R),
      loadWorkJ:loadWork, loadTorqueNm:drag*omega*omega, grabbed, gripNm, gripWorkJ, detentLossJ, resizeGasJ, resizeKineticJ,
      torqueNm:(pressure-AMBIENT)*geometry.sweptSlope, mm:geometry.descent*MM_PER_M,
      velocity:geometry.slope*omega, massKg:mass, volumeM3:geometry.volume, internalJ:internal,
      kineticJ:kinetic, heatJ:heat, enthalpyJ:enthalpy, gasWorkJ:gasWork, shaftWorkJ:shaftWork,
    }
  }
}
