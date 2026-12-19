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
const DRIVE_INTERVAL_S=0.002, ANGLE_EPS_DEG=1e-9
const BAD_DRIVE="Expected a finite crank position and signed drive speed"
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
  return {heatJ,sparkEnabled,ignitionDeg,armed:true,sparked:false,burnDeg:0}
}

/** A prescribed hand motion. Follow an unwrapped target at the measured rate
 * without passing it, even while the gas solver is taking small substeps. */
export function crankDrive(targetDeg:number,driveRpm:number,previousDeg:number) {
  if (![targetDeg,driveRpm,previousDeg].every(Number.isFinite)) throw new RangeError(BAD_DRIVE)
  const omega=driveRpm*RAD_PER_RPM
  const distance=targetDeg-previousDeg
  if (distance*omega<=0 || Math.abs(distance)<ANGLE_EPS_DEG)
    return {deg:previousDeg,dt:DRIVE_INTERVAL_S,omega:0}
  const travel=Math.min(STEP_DEG,Math.abs(omega)*DRIVE_INTERVAL_S/RAD)
  const deg=Math.abs(distance)<=travel ? targetDeg : previousDeg+Math.sign(omega)*travel
  const dt=(deg-previousDeg)*RAD/omega
  return dt>0 ? {deg,dt,omega} : {deg:previousDeg,dt:DRIVE_INTERVAL_S,omega:0}
}

function cyclePhase(deg:number) {
  const phase=deg%CYCLE_DEG
  return phase<0 ? phase+CYCLE_DEG : phase
}

function stroke(deg:number) {
  if (deg<HALF_TURN) return INTAKE
  if (deg<TURN) return COMPRESSION
  return deg<POWER_END ? POWER : EXHAUST
}

// Shared slider-crank physics for individual chambers on any shaft.
export const engineGas=Object.freeze({AMBIENT,INLET_K,GAS_R,GAMMA,PA_PER_BAR,MM_PER_M,MS_PER_S,
  STEP_DEG,STEP_RAD,HOLD_INTERVAL_S,DRIVE_INTERVAL_S,BREAKAWAY_NM,ignition,stroke})

export function validateEngine(spec:EngineSpec,startDeg:number) {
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
}

export function exhaustArea(spec:EngineSpec,phase:number,holding:boolean,signedStepDeg=holding ? 0 : STEP_DEG) {
  const open=CYCLE_DEG-(spec.camDurationDeg ?? standardCamDeg)
  const angle=cyclePhase(phase-signedStepDeg/2)
  return angle>open ? valveAt(spec,angle-open).area : 0
}

// Symmetric compression and expansion around this constant-volume step
// keep the energy accounting identical for one cylinder and a bank.
export function chargeStep(spec:EngineSpec,firing:ReturnType<typeof ignition>,mass:number,freshKg:number,
                           compressed:number,mid:number,phase:number,dt:number,holding:boolean,
                           outlet?:InstanceType<typeof native.Exhaust>,
                           coupled?:{mass:number;energy:number;jetJ:number},
                           signedStepDeg=holding ? 0 : STEP_DEG) {
  const camDurationDeg=spec.camDurationDeg ?? standardCamDeg
  const exhaustOpen=CYCLE_DEG-camDurationDeg
  const middle=cyclePhase(phase-signedStepDeg/2)
  const exhausting=middle>exhaustOpen
  const angle=middle-(exhausting ? exhaustOpen : 0)
  // The elapsed time is positive in both directions. A reversed crank still
  // pumps through the ports, but cannot undo a burn or fire a charge again.
  const forward=signedStepDeg>0, previous=phase-signedStepDeg
  if (forward && phase>0 && previous<=0) {
    freshKg=0
    firing={...firing,armed:true,sparked:false,burnDeg:0}
  }
  if (signedStepDeg<0 && firing.armed && (exhausting || (middle<camDurationDeg && firing.sparked)))
    firing={...firing,armed:false}
  if (forward && phase>=camDurationDeg && previous<camDurationDeg && firing.armed)
    firing=ignition(spec,camDurationDeg)
  const spark=forward && firing.sparkEnabled && firing.armed && !firing.sparked &&
    phase>=firing.ignitionDeg && previous<firing.ignitionDeg
  if (spark) firing={...firing,sparked:true}
  // Let waves leave the domain even when the valve is shut.
  const exhaust=outlet?.step(dt,mass,compressed,mid,exhaustArea(spec,phase,holding,signedStepDeg))
  let halfway=compressed, heat=0, enthalpy=0, exhaustKg=0, exhaustJetJ=0, intakeKg=0
  if (middle>=camDurationDeg && middle<=exhaustOpen) {
    const sinceSpark=phase-firing.ignitionDeg
    const chargeHeat=Math.min(firing.heatJ,HEAT_PER_KG_AIR*freshKg)
    if (forward && firing.armed && firing.sparked && sinceSpark>firing.burnDeg && firing.burnDeg<BURN_DURATION_DEG) {
      heat=released(chargeHeat,sinceSpark)-released(chargeHeat,firing.burnDeg)
      firing={...firing,burnDeg:Math.min(BURN_DURATION_DEG,sinceSpark)}
    }
    halfway+=heat
  } else {
    const transfer=coupled ?? exhaust
    const port=exhausting && transfer ? transfer :
      portExchange(mass,compressed,mid,valveAt(spec,angle,exhausting ? 1 : spec.throttle).area,dt)
    if (exhausting) {
      exhaustKg=mass-port.mass
      exhaustJetJ=port.jetJ
    } else {
      // Backflow during late closing removes a well-mixed fraction.
      intakeKg=port.mass-mass
      freshKg=intakeKg>=0 ? freshKg+intakeKg : freshKg*port.mass/mass
    }
    mass=port.mass
    halfway=port.energy
    enthalpy=halfway-compressed
  }
  return {mass,freshKg,halfway,heat,enthalpy,intakeKg,exhaustKg,exhaustJetJ,exhaust,firing,spark}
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
    grabbed:false, sliding:false, slipDeg:0, handStarted:false, manual:false,
  }
}

type EngineState=ReturnType<typeof initialState> & { readonly exhaust?:Float64Array }
type Grip={readonly targetDeg:number|null;readonly driveRpm?:number}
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
  const {camDurationDeg=standardCamDeg,valve=standardValve}=spec
  const {portRadiusM,stemRadiusM}=valve
  validateEngine(spec,startDeg)
  const outlet=spec.exhaustHeadM===undefined ? undefined : new native.Exhaust(portRadiusM,stemRadiusM,spec.exhaustHeadM)
  // A quadratic dynamometer load. For a fixed angular interval and
  // inertia, dE/dθ = -kω² = -2kE/I has an exact exponential decay.
  const referenceSpeed2=(loadReferenceRpm*RAD_PER_RPM)**2
  const endDeg=startDeg+cycles*CYCLE_DEG
  const saved=history.resume
  let {deg,geometry,bore,omega,kinetic,mass,internal,firing,freshKg,ms,heat,enthalpy,gasWork,shaftWork,
    loadWork,resizeGasJ,resizeKineticJ,gripWorkJ,detentLossJ,grabbed,sliding,slipDeg,handStarted,manual}
    =saved ?? initialState(spec,camDurationDeg)
  if (saved) {
    if (!!saved.exhaust!==!!outlet) throw new RangeError(BAD_SETUP)
    if (saved.exhaust) outlet!.restore(saved.exhaust)
  }
  // Returning through the start angle must not repeat the warm-up, zero
  // the clock or drop samples while the crank is being driven backwards.
  let initial=!saved, started=!!saved
  // The viewer asks once per delivered frame, not once per crank degree.
  // Geometry and firing are replaced as a whole at each reconfiguration.
  history.capture=()=>({
    deg,geometry,bore,omega,kinetic,mass,internal,firing,freshKg,ms,heat,enthalpy,gasWork,shaftWork,
    loadWork,resizeGasJ,resizeKineticJ,gripWorkJ,detentLossJ,grabbed,sliding,slipDeg,handStarted,manual,
    exhaust:outlet?.checkpoint(),
  })
  while (!started || deg<endDeg) {
    // Resize at fixed angle and speed. Keep the trapped charge and entropy,
    // and account for work on the charge and replacing the moving piston
    // separately from shaft work. The exhaust grid and burn stay intact.
    if (spec.boreM!==bore) {
      if (!(spec.boreM>0 && spec.pistonKg>0 && Number.isFinite(spec.boreM+spec.pistonKg)))
        throw new RangeError(BAD_SETUP)
      const resized=linkage(spec,deg)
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
    // A measured drag prescribes the shaft motion. Angle-only programs
    // still apply their torque-limited grip and let the flywheel slip.
    const target=started ? grip?.targetDeg ?? null : null
    const drive=target!==null && grip?.driveRpm!==undefined ? crankDrive(target,grip.driveRpm,deg) : undefined
    if (target!==null && (!grabbed || manual!==!!drive)) {
      manual=!!drive
      if (!manual && omega<0) {
        // An angle-only grip arrests a reverse coast before engaging.
        detentLossJ+=kinetic
        omega=kinetic=0
      }
      sliding=!drive && omega*GRIP_DAMPING>GRIP_LIMIT_NM
      slipDeg=0
      handStarted=true
    }
    grabbed=target!==null
    // At rest, use the work required to traverse the next degree rather
    // than a point torque, which can underestimate compression near TDC.
    const sign=omega<0 ? -1 : 1
    const stepRad=manual ? Math.min(STEP_RAD,Math.abs(omega)*DRIVE_INTERVAL_S) : STEP_RAD
    let gasNm=0
    if (!drive && (omega===0 || (handStarted && !grabbed && kinetic<GRIP_LIMIT_NM*STEP_RAD))) {
      const workTo=(rad:number)=>{
        const v=linkage(spec,deg+sign*rad/RAD).volume
        return internal*(1-(geometry.volume/v)**(GAMMA-1))-AMBIENT*(v-geometry.volume)
      }
      gasNm=workTo(STEP_RAD)/STEP_RAD
      // After hand cranking, leave the shaft available for another pull.
      // If the remaining energy cannot carry it through a full degree,
      // the stop dissipates that sub-degree remainder in either direction.
      if (omega!==0 && (kinetic+gasNm*STEP_RAD<=0 || (stepRad<STEP_RAD && kinetic+workTo(stepRad)<=0))) {
        detentLossJ+=kinetic
        omega=kinetic=0
      }
    }
    let gripNm=target===null || drive ? 0 : gripTorque(target+slipDeg,deg,omega,gasNm)
    const startingTorque=gasNm+gripNm
    const holding=drive ? drive.omega===0 : omega===0 && (manual || startingTorque<=BREAKAWAY_NM)
    const stepDeg=initial || holding ? 0 : drive ? drive.deg-deg : sign*stepRad/RAD
    deg+=stepDeg
    const phase=cyclePhase(deg)
    let spark=false
    let exhaustKg=0,intakeKg=0,exhaustJetJ=0
    let intervalMs=0, outletPa=AMBIENT, probePa:Float64Array|undefined
    if (!initial) {
      const next = holding ? geometry : linkage(spec,deg)
      const dV = next.volume-geometry.volume
      const mid = holding ? geometry.volume : linkage(spec,deg-stepDeg/2).volume
      const compressed = internal*(geometry.volume/mid)**(GAMMA-1)
      let dt:number
      if (drive) dt=drive.dt
      else if (holding) dt=manual ? DRIVE_INTERVAL_S : HOLD_INTERVAL_S
      else if (omega===0) dt=Math.sqrt(2*stepRad*geometry.inertia/startingTorque)
      else if (grabbed) {
        // Predict the transit time with adiabatic gas work. At the last
        // braking degree the mean speed can be half the entering speed.
        const gas=internal-compressed*(mid/next.volume)**(GAMMA-1)-AMBIENT*dV
        const energy=Math.max(0,kinetic+gas+gripNm*STEP_RAD)
        dt=2*STEP_RAD/(omega+Math.sqrt(2*energy/next.inertia))
      } else dt=stepRad/Math.abs(omega)
      const exchange=chargeStep(spec,firing,mass,freshKg,compressed,mid,phase,dt,holding,outlet,undefined,stepDeg)
      const {halfway,exhaust}=exchange
      firing=exchange.firing
      spark=exchange.spark
      if (exhaust) {
        outletPa=exhaust.outletPa
        probePa=exhaust.probePa
      }
      mass=exchange.mass
      freshKg=exchange.freshKg
      heat+=exchange.heat
      enthalpy+=exchange.enthalpy
      intakeKg=exchange.intakeKg
      exhaustKg=exchange.exhaustKg
      exhaustJetJ=exchange.exhaustJetJ
      const end=halfway*(mid/next.volume)**(GAMMA-1)
      const work=(internal-compressed)+(halfway-end)
      internal=end
      gasWork+=work
      const transfer=work-AMBIENT*dV
      shaftWork+=transfer
      let available=kinetic+transfer
      if (drive) {
        // Account separately for the impulse that arrests the flywheel
        // at a stationary grab. While moving, solve the work the hand
        // supplies against the compressed gas and quadratic brake.
        const moving=stepDeg*RAD
        const absorbed=drag*drive.omega**2*Math.abs(moving)
        const desired=next.inertia*drive.omega**2/2
        if (holding) {
          detentLossJ+=kinetic
          gripNm=-((GAMMA-1)*internal/next.volume-AMBIENT)*next.sweptSlope
        } else {
          const manualWork=desired-available+absorbed
          gripNm=manualWork/moving
          gripWorkJ+=manualWork
        }
        loadWork+=absorbed
        kinetic=desired
        omega=drive.omega
        intervalMs=MS_PER_S*dt
      } else {
        if (target!==null && !holding) {
          // Limit braking work in the last degree to the available energy.
          const stop=available+gripNm*STEP_RAD<BREAKAWAY_NM*STEP_RAD && available<=GRIP_LIMIT_NM*STEP_RAD
          const manualWork=stop ? -available : gripNm*STEP_RAD
          if (manualWork>GRIP_LIMIT_NM*STEP_RAD) return
          gripNm=manualWork/STEP_RAD
          gripWorkJ+=manualWork
          available+=manualWork
        } else if (!holding && available<=0 && started) return
        const absorbed=-available*Math.expm1(-4*drag*stepRad/(geometry.inertia+next.inertia))
        loadWork+=absorbed
        kinetic=available-absorbed
        const nextOmega=kinetic===0 ? 0 : sign*speed(next.inertia,kinetic)
        // A spinning wheel slips through the handle until it stops. Pick up
        // at the new contact angle so the first small drag can move it.
        if (target!==null && sliding && nextOmega===0) {
          slipDeg=deg-target
          sliding=false
        }
        intervalMs=grabbed || omega===0 || manual ? MS_PER_S*dt
          : MS_PER_S*stepRad*(1/omega+1/nextOmega)/2
        omega=nextOmega
      }
      ms+=intervalMs
      geometry=next
    }
    // Integrate up to the scrubbed state first. Do not restart the engine
    // at the configured RPM partway through a stroke.
    initial=false
    if (!started && deg<startDeg) continue
    const first=!started
    if (first) ms=heat=enthalpy=gasWork=shaftWork=loadWork=0
    started=true
    const pressure=(GAMMA-1)*internal/geometry.volume
    yield {
      ms, angleDeg:deg, stroke:stroke(phase), rpm:omega/RAD_PER_RPM,
      ...(outlet && {outletPa,intervalMs:first ? 0 : intervalMs,probePa:first ? undefined : probePa}),
      spark:Number(spark && deg<endDeg), exhaustKg:first ? 0 : exhaustKg,
      intakeKg:first ? 0 : intakeKg,
      exhaustJetJ:first ? 0 : exhaustJetJ,
      pressureBar:pressure/PA_PER_BAR, temperatureK:pressure*geometry.volume/(mass*GAS_R),
      loadWorkJ:loadWork, loadTorqueNm:drag*omega*Math.abs(omega), grabbed, gripNm, gripWorkJ, detentLossJ, resizeGasJ, resizeKineticJ,
      torqueNm:(pressure-AMBIENT)*geometry.sweptSlope, mm:geometry.descent*MM_PER_M,
      velocity:geometry.slope*omega, massKg:mass, volumeM3:geometry.volume, internalJ:internal,
      kineticJ:kinetic, heatJ:heat, enthalpyJ:enthalpy, gasWorkJ:gasWork, shaftWorkJ:shaftWork,
    }
  }
}
