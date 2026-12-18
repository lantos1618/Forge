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
export const standardValve=Object.freeze({portRadiusM:0.0035,stemRadiusM:0.0012,liftM:0.0035,discharge:0.7})
const BAD_PORT="Expected positive valve lift, free port area and discharge coefficient up to one"
export const exhaustStartDeg=POWER_END
export const loadReferenceRpm=3200
const BURN_DURATION_DEG = 46, STEP_DEG = 1
const BAD_SETUP = "Expected positive engine dimensions, inertia and speed, and finite nonnegative heat"
const BAD_ANGLE = "Choose a whole crank angle between 0 and 720 degrees"
const STALL = "Crank stalled before completing a cycle"
const INTAKE = "Intake", COMPRESSION = "Compression", POWER = "Expansion", EXHAUST = "Exhaust"

export interface EngineSpec {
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

// Use the same cam for the displayed poppet and the gas port. Slope is
// displacement per radian. The annulus around the stem limits full lift.
export function valveAt(spec:EngineSpec,angleDeg:number) {
  const {portRadiusM,stemRadiusM,liftM,discharge}=spec.valve ?? standardValve
  if (angleDeg<=0 || angleDeg>=HALF_TURN) return {lift:0,slope:0,area:0}
  const angle=angleDeg*RAD, lift=liftM*Math.sin(angle)**2
  const curtain=2*Math.PI*portRadiusM*lift
  const port=Math.PI*(portRadiusM**2-stemRadiusM**2)
  return {lift,slope:liftM*Math.sin(2*angle),area:discharge*Math.min(curtain,port)}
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

function stroke(deg:number) {
  if (deg<HALF_TURN) return INTAKE
  if (deg<TURN) return COMPRESSION
  return deg<POWER_END ? POWER : EXHAUST
}

function speed(inertia:number, energy:number) {
  if (!(energy>0)) throw new RangeError(STALL)
  return Math.sqrt(2*energy/inertia)
}

export function engineCycle(spec:EngineSpec,startDeg=0,cycles=1) {
  if (!Number.isSafeInteger(cycles) || cycles<1) throw new RangeError(BAD_CYCLES)
  const samples=Array.from(engineSteps(spec,startDeg,cycles))
  // The complete-cycle API guarantees its integration horizon. A streaming
  // client can instead inspect the partial run up to the point of stall.
  if (samples.length!==cycles*CYCLE_DEG/STEP_DEG+1) throw new RangeError(STALL)
  return samples
}

// Live and recorded studies advance the same crank and gas state. Without
// a cycle count the generator stops only when the caller stops pulling.
export function* engineSteps(spec:EngineSpec, startDeg=0, cycles=Infinity) {
  const {boreM,strokeM,rodM,clearanceM,inertiaKgM2,pistonKg,rodKg,initialRpm,heatJ,advanceDeg} = spec
  if (![boreM,strokeM,rodM,clearanceM,inertiaKgM2,pistonKg,rodKg,initialRpm].every(v=>Number.isFinite(v)&&v>0)
      || rodM<=strokeM/2 || !(Number.isFinite(heatJ) && heatJ>=0)
      || !(advanceDeg>=0 && advanceDeg<=HALF_TURN)) throw new RangeError(BAD_SETUP)
  if (!Number.isInteger(startDeg) || startDeg<0 || startDeg>CYCLE_DEG) throw new RangeError(BAD_ANGLE)
  const {portRadiusM,stemRadiusM,liftM,discharge}=spec.valve ?? standardValve
  if (!(Number.isFinite(portRadiusM+stemRadiusM+liftM+discharge) && portRadiusM>stemRadiusM &&
      stemRadiusM>=0 && liftM>0 && discharge>0 && discharge<=1)) throw new RangeError(BAD_PORT)

  const {sparkEnabled=true,loadNm=0}=spec
  if (!Number.isFinite(loadNm) || loadNm<0) throw new RangeError(BAD_SETUP)
  // A quadratic dynamometer load. For a fixed angular interval and
  // inertia, dE/dθ = -kω² = -2kE/I has an exact exponential decay.
  const drag=loadNm/(loadReferenceRpm*RAD_PER_RPM)**2
  let loadWork=0
  const ignitionDeg = TURN-advanceDeg
  const firstSample = Math.ceil(ignitionDeg/STEP_DEG)*STEP_DEG
  const endDeg=startDeg+cycles*CYCLE_DEG
  let geometry = linkage(spec,0)
  let omega = initialRpm*RAD_PER_RPM
  let kinetic = geometry.inertia*omega*omega/2
  let mass = AMBIENT*geometry.volume/(GAS_R*INLET_K)
  let internal = AMBIENT*geometry.volume/(GAMMA-1)
  let ms=0, heat=0, enthalpy=0, gasWork=0, shaftWork=0
  for (let deg=0; deg<=endDeg; deg+=STEP_DEG) {
    const phase = deg % CYCLE_DEG
    let exhaustKg=0,intakeKg=0,exhaustJetJ=0
    if (deg>0) {
      const next = linkage(spec,deg)
      const dV = next.volume-geometry.volume
      const mid = linkage(spec,deg-STEP_DEG/2).volume
      const compressed = internal*(geometry.volume/mid)**(GAMMA-1)
      let halfway=compressed
      if (phase>HALF_TURN && phase<=POWER_END) {
        const sinceSpark = phase-ignitionDeg
        const dQ = sparkEnabled ? released(heatJ,sinceSpark)-released(heatJ,sinceSpark-STEP_DEG) : 0
        halfway+=dQ
        heat+=dQ
      } else {
        const exhausting=phase>POWER_END || phase===0
        const angle=(phase || CYCLE_DEG)-STEP_DEG/2-(exhausting ? POWER_END : 0)
        const {area}=valveAt(spec,angle)
        const port=portExchange(mass,compressed,mid,area,STEP_DEG*RAD/omega)
        if (exhausting) {
          exhaustKg=mass-port.mass
          exhaustJetJ=port.jetJ
        } else intakeKg=port.mass-mass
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
      const available=kinetic+transfer
      if (available<=0 && deg>startDeg) return
      const absorbed=-available*Math.expm1(-4*drag*STEP_DEG*RAD/(geometry.inertia+next.inertia))
      loadWork+=absorbed
      kinetic=available-absorbed
      const nextOmega=speed(next.inertia,kinetic)
      ms+=MS_PER_S*STEP_DEG*RAD*(1/omega+1/nextOmega)/2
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
      spark:Number(sparkEnabled && deg<endDeg && phase===firstSample), exhaustKg:deg===startDeg ? 0 : exhaustKg,
      intakeKg:deg===startDeg ? 0 : intakeKg,
      exhaustJetJ:deg===startDeg ? 0 : exhaustJetJ,
      pressureBar:pressure/PA_PER_BAR, temperatureK:pressure*geometry.volume/(mass*GAS_R),
      loadWorkJ:loadWork, loadTorqueNm:drag*omega*omega,
      torqueNm:(pressure-AMBIENT)*geometry.sweptSlope, mm:geometry.descent*MM_PER_M,
      velocity:geometry.slope*omega, massKg:mass, volumeM3:geometry.volume, internalJ:internal,
      kineticJ:kinetic, heatJ:heat, enthalpyJ:enthalpy, gasWorkJ:gasWork, shaftWorkJ:shaftWork,
    }
  }
}
