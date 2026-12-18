import { Diaphragm, type DiaphragmMesh, type DiaphragmSample } from "./Diaphragm.ts"

// Illustrative initial conditions in SI. The spark prescribes heat only.
// This uniform, calorically perfect gas has no species or flame model.
export const burstRadius=0.025, burstDepth=0.030
export const burstDuration=0.00035, burstHeat=350
const BAR=1e5, MS=1e-3, ATMOSPHERE=BAR, AMBIENT_K=293.15
const GAS_R=287.05, GAMMA=1.4, EXPONENT=GAMMA-1, CP=GAMMA*GAS_R/EXPONENT
const CRITICAL=(2/(GAMMA+1))**(GAMMA/EXPONENT), DISCHARGE=0.70
const INITIAL_VOLUME=Math.PI*burstRadius**2*burstDepth
const INITIAL_ENERGY=ATMOSPHERE*INITIAL_VOLUME/EXPONENT
const INITIAL_MASS=ATMOSPHERE*INITIAL_VOLUME/(GAS_R*AMBIENT_K)
const FRAME_INTERVALS=80, MAX_COUPLING_STEP=2.5e-6, WINDOW=1.6*MS, BLOWDOWN=MS
const MAX_STEPS=100000
const BAD_INPUT="Expected a finite nonnegative heat input and a positive, resolvable pulse duration"
const INVALID_GAS="Chamber left its positive mass, energy or volume range"

export type BurstOptions={thickness:number,heat:number,duration:number,rings?:number}
export type BurstFrame=DiaphragmSample & {
  ms:number, pressureBar:number, temperatureK:number, mesh:DiaphragmMesh,
  chamberVolume:number, mass:number, massOut:number, massIn:number, flow:number,
  internalEnergy:number, heatAdded:number, energyOut:number, energyIn:number,
  work:number, sheetWork:number, massResidual:number, energyResidual:number,
}

// Difference from ambient in Pa. Subtract the equilibrium energy before
// scaling so zero pressure difference remains exactly zero at rest.
function differential(energy:number,volume:number) {
  return (energy-ATMOSPHERE*volume/EXPONENT)*EXPONENT/volume
}
function temperature(energy:number,mass:number) {
  return AMBIENT_K*(energy/INITIAL_ENERGY)*(INITIAL_MASS/mass)
}

// Quasi-steady isentropic orifice. Below the critical pressure ratio,
// downstream pressure no longer changes the throat mass flux.
function rate(area:number,high:number,low:number,kelvin:number) {
  const ratio=Math.max(CRITICAL,low/high)
  const speed=Math.sqrt(2*CP*kelvin*(1-ratio**(EXPONENT/GAMMA)))
  return DISCHARGE*area*high/(GAS_R*kelvin)*ratio**(1/GAMMA)*speed
}

class Chamber {
  volume=INITIAL_VOLUME
  mass=INITIAL_MASS
  energy=INITIAL_ENERGY
  massOut=0
  massIn=0
  energyOut=0
  energyIn=0
  work=0
  heatAdded=0

  heat(t:number,options:BurstOptions) {
    const u=Math.min(1,t/options.duration)
    const total=options.heat*u*u*(3-2*u)
    this.energy+=total-this.heatAdded
    this.heatAdded=total
  }

  // Exchange enthalpy, stopping at pressure equilibrium. For finite
  // adiabatic outflow, integrating dU=Cp*T*dm gives U/U0=(m/m0)^gamma.
  exchange(dt:number,area:number) {
    if (!area) return
    const excess=this.energy-ATMOSPHERE*this.volume/EXPONENT
    if (!excess) return
    const dp=excess*EXPONENT/this.volume
    if (excess>0) {
      const gasT=temperature(this.energy,this.mass)
      const initial=rate(area,ATMOSPHERE+dp,ATMOSPHERE,gasT)
      const mid=Math.min(excess,dt*initial*CP*gasT)/2
      const midT=gasT*(1-mid/this.energy)**(EXPONENT/GAMMA)
      const midP=ATMOSPHERE+(excess-mid)*EXPONENT/this.volume
      const energy=Math.min(excess,dt*rate(area,midP,ATMOSPHERE,midT)*CP*midT)
      const mass=-this.mass*Math.expm1(Math.log1p(-energy/this.energy)/GAMMA)
      this.energy-=energy; this.mass-=mass
      this.energyOut+=energy; this.massOut+=mass
    } else {
      const initial=rate(area,ATMOSPHERE,ATMOSPHERE+dp,AMBIENT_K)
      const mid=Math.min(-excess,dt*initial*CP*AMBIENT_K)/2
      const midP=ATMOSPHERE+(excess+mid)*EXPONENT/this.volume
      const energy=Math.min(-excess,dt*rate(area,ATMOSPHERE,midP,AMBIENT_K)*CP*AMBIENT_K)
      const mass=energy/(CP*AMBIENT_K)
      this.energy+=energy; this.mass+=mass
      this.energyIn+=energy; this.massIn+=mass
    }
  }
}

/** SI inputs. Duration is the heat pulse width. Frame pressure is absolute
 * bar, flow is mean outward kg/s over the last frame. Signed gas work and
 * sheet work are in J. Their difference is work against the atmosphere. */
export function runBurst(options:BurstOptions):BurstFrame[] {
  return Array.from(burstSteps(options))
}

export function* burstSteps(options:BurstOptions,live=false) {
  const {duration,heat,thickness}=options
  const window=Math.max(WINDOW,duration+BLOWDOWN)
  const frameTime=window/FRAME_INTERVALS
  const substeps=Math.ceil(frameTime/MAX_COUPLING_STEP)
  if (!(duration>0 && substeps*FRAME_INTERVALS<=MAX_STEPS && heat>=0 && Number.isFinite(heat)))
    throw new RangeError(BAD_INPUT)
  const dt=frameTime/substeps
  const sheet=new Diaphragm({radius:burstRadius,thickness,rings:options.rings})
  const gas=new Chamber()
  let s=sheet.sample(), previousOut=0
  for (let frame=0;live || frame<=FRAME_INTERVALS;frame++) {
    if (frame) for (let i=0;i<substeps;i++) {
      const time=((frame-1)*substeps+i)*dt
      // Split heat and exchange around the mechanical step. The two flow
      // evaluations see the actual aperture before and after fracture.
      gas.heat(time+dt/2,options)
      gas.exchange(dt/2,s.openingArea)
      const dp=differential(gas.energy,gas.volume)
      const previousVolume=s.volume
      s=sheet.step(dt,dp)
      const work=(ATMOSPHERE+dp)*(s.volume-previousVolume)
      gas.volume=INITIAL_VOLUME+s.volume
      gas.energy-=work
      gas.work+=work
      if (!(gas.volume>0 && gas.energy>0 && Number.isFinite(gas.energy+gas.volume)))
        throw new RangeError(INVALID_GAS)
      gas.exchange(dt/2,s.openingArea)
      gas.heat(time+dt,options)
      if (!(gas.mass>0 && gas.energy>0 && Number.isFinite(gas.mass+gas.energy)))
        throw new RangeError(INVALID_GAS)
    }
    const netOut=gas.massOut-gas.massIn
    yield {...s,ms:frame*frameTime/MS,mesh:sheet.mesh(),
      pressureBar:(ATMOSPHERE+differential(gas.energy,gas.volume))/BAR,
      temperatureK:temperature(gas.energy,gas.mass),
      chamberVolume:gas.volume,mass:gas.mass,massOut:gas.massOut,massIn:gas.massIn,
      flow:(netOut-previousOut)/frameTime,
      internalEnergy:gas.energy,heatAdded:gas.heatAdded,energyOut:gas.energyOut,energyIn:gas.energyIn,
      work:gas.work,sheetWork:gas.work-ATMOSPHERE*s.volume,
      massResidual:gas.mass-INITIAL_MASS+netOut,
      energyResidual:gas.energy-INITIAL_ENERGY-gas.heatAdded+gas.work+gas.energyOut-gas.energyIn,
    }
    previousOut=netOut
  }
}
