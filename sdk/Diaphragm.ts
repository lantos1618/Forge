// Reduced thin-sheet dynamics. Positions and thickness in m, time in s,
// pressure and stress in Pa. The sample material is illustrative. Fracture
// thresholds have not been calibrated against coupons or a particular alloy.
export const aluminiumLabel="Illustrative aluminium · uncalibrated"
export const sheetAluminium = {
  density:2700, youngsModulus:69e9, poissonsRatio:0.33,
  yieldStress:90e6, hardening:350e6, fractureStrain:0.10, shearStrength:85e6,
} as const
export type SheetMaterial = { [K in keyof typeof sheetAluminium]: number }
export type DiaphragmOptions = {
  radius:number, thickness:number, material?:Partial<SheetMaterial>,
  rings?:number, sectors?:number,
}
export type DiaphragmMesh = { vertices:Float32Array, triangles:Uint32Array, damage:Float32Array,
  velocities:Float32Array, masses:Float64Array, stress:Float32Array }
// Opening area in m² and signed swept volume in m³. Stress and strain
// report peak membrane values. Damage values retain the largest fraction
// of each failure criterion reached. Counts refer to split seams and released supports.
export type DiaphragmSample = {
  time:number, centerZ:number, maxZ:number, openingArea:number, volume:number,
  peakStress:number, plasticStrain:number, shearDamage:number, tearDamage:number,
  torn:number, sheared:number, maxSpeed:number,
}
const DEFAULT_RINGS=6, DEFAULT_SECTORS=6, MIN_SECTORS=3, XYZ=3
const MAX_ELEMENTS=131072, MAX_STEPS=1000000
const MEMBRANE_CFL=0.35, BENDING_CFL=0.08, TURN=2*Math.PI
// Fixed reference data can be regenerated. Retain the exact integrator
// precision for positions, moment history and plastic strains.
const POINT_STATE=["x","y","z","vx","vy","vz","area","plasticBend","rim","shear","damage"] as const
const FACE_STATE=["xx","yy","xy","strain","tensile","stress"] as const
const POINT_WIDTH=POINT_STATE.length+2 // original vertex and free edge
const FACE_WIDTH=XYZ+FACE_STATE.length+1 // corner ids and fracture flag
const CHECKPOINT_OVERHEAD=512
const BAD_GEOMETRY="Invalid sheet dimensions or polar mesh resolution"
const BAD_MATERIAL="Invalid sheet material"
const BAD_STEP="Expected a finite pressure and a nonnegative, resolvable time interval"
const UNSTABLE="Sheet left its numerical range. Reduce the step or load."
const positive=(x:number)=>x>0 && Number.isFinite(x)

class Point {
  id:number; origin:number
  x0:number; y0:number
  x:number; y:number; z=0
  vx=0; vy=0; vz=0
  fx=0; fy=0; fz=0
  nx=0; ny=0; nz=0
  area=0; moment=0; curvature=0; plasticBend=0
  rim=0; shear=0; damage=0
  attached=true; freeEdge=false
  faces:Face[]=[]
  constructor(id:number, x:number, y:number) {
    this.id=this.origin=id; this.x=this.x0=x; this.y=this.y0=y
  }
}
type Face = {
  a:Point, b:Point, c:Point, area:number, bx:number, by:number, cx:number, cy:number,
  ab:number, bc:number, ca:number, xx:number, yy:number, xy:number, strain:number,
  tensile:number, split:boolean, stress:number,
}

// Constant strain triangles in the original XY material frame. The same
// reference gradients give cotangent weights for the plate Laplacian.
function face(a:Point,b:Point,c:Point):Face {
  const ux=b.x-a.x, uy=b.y-a.y, vx=c.x-a.x, vy=c.y-a.y
  const det=ux*vy-uy*vx, area=det/2
  if (!positive(area)) throw new RangeError(BAD_GEOMETRY)
  const bx=vy/det, by=-vx/det, cx=-uy/det, cy=ux/det
  const bc=-area*(bx*cx+by*cy)
  const ab=area*(bx*bx+by*by)-bc, ca=area*(cx*cx+cy*cy)-bc
  const f={a,b,c,area,bx,by,cx,cy,ab,bc,ca,xx:0,yy:0,xy:0,strain:0,tensile:0,split:false,stress:0}
  for (const p of [a,b,c]) {
    p.area+=area/3
    p.faces.push(f)
  }
  return f
}

// Ring i has i times the first ring's vertex count. Merge the two
// angular sequences so that arc lengths stay comparable to radial pitch.
function disk(radius:number,rings:number,sectors:number) {
  const points=[new Point(0,0,0)], faces:Face[]=[]
  for (let r=1;r<=rings;r++) {
    const n=r*sectors, m=n-sectors, start=points.length
    const distance=radius*r/rings, edge=2*radius*Math.sin(Math.PI/n)
    for (let i=0;i<n;i++) {
      const angle=TURN*i/n
      const p=new Point(points.length,distance*Math.cos(angle),distance*Math.sin(angle))
      if (r===rings) p.rim=edge
      points.push(p)
    }
    const outer=(i:number)=>points[start+i%n]
    const inner=(j:number)=>m ? points[start-m+j%m] : points[0]
    let i=0,j=0
    while (i<n || j<m) {
      const a=inner(j), b=outer(i)
      if (j===m || (i+1)*m<=(j+1)*n) faces.push(face(a,b,outer(++i)))
      else faces.push(face(a,b,inner(++j)))
    }
  }
  return {points,faces}
}

// A seam runs between a pair of originally coincident edges. Boundary
// edges separate from a fixed copy of the clamped perimeter.
type End={x:number,y:number,z:number}
type Seam={a:Point,b:Point,c:End,d:End}
function curtain(a:End,b:End,c:End) {
  const dx=b.x-a.x, dy=b.y-a.y, dz=b.z-a.z
  const ex=c.x-a.x, ey=c.y-a.y, ez=c.z-a.z
  return Math.hypot(dy*ez-dz*ey,dz*ex-dx*ez,dx*ey-dy*ex)/2
}
function corners(f:Face) { return [f.a,f.b,f.c] }

// Split an incident fan without discarding a single face. Both copies
// inherit the same velocity. Each carries only its own rest-area share.
function separate(points:Point[],p:Point,other:Face[]) {
  const q=new Point(points.length,p.x0,p.y0)
  q.origin=p.origin
  q.x=p.x; q.y=p.y; q.z=p.z
  q.vx=p.vx; q.vy=p.vy; q.vz=p.vz
  q.damage=p.damage; q.plasticBend=p.plasticBend
  p.freeEdge=q.freeEdge=true
  q.faces=other
  p.faces=p.faces.filter(f=>!other.includes(f))
  for (const f of other) {
    if (f.a===p) f.a=q
    else if (f.b===p) f.b=q
    else f.c=q
  }
  for (const point of [p,q]) point.area=point.faces.reduce((area,f)=>area+f.area/XYZ,0)
  points.push(q)
}

// Neighbours of an opening can become joined only by a single vertex.
// Split each disconnected fan to prevent spurious point constraints.
function splitFans(points:Point[],p:Point) {
  if (p.rim || p.faces.length<2) return
  const fan=new Set([p.faces[0]]), neighbours=new Set<Point>()
  for (const f of fan) {
    for (const q of corners(f)) if (q!==p) neighbours.add(q)
    for (const g of p.faces) if (corners(g).some(q=>neighbours.has(q))) fan.add(g)
  }
  if (fan.size===p.faces.length) return
  separate(points,p,p.faces.filter(f=>!fan.has(f)))
  splitFans(points,points[points.length-1])
}

function fracture(points:Point[],f:Face,angle:number) {
  // Choose the most connected free corner. Divide its incident triangles
  // by the line perpendicular to the principal tensile direction.
  const nx=Math.cos(angle), ny=Math.sin(angle)
  for (const p of corners(f).sort((a,b)=>b.faces.length-a.faces.length)) {
    if (p.rim || p.faces.length<2) continue
    const across=p.faces.filter(g=>
      nx*(g.a.x0+g.b.x0+g.c.x0-XYZ*p.x0)+ny*(g.a.y0+g.b.y0+g.c.y0-XYZ*p.y0)>0)
    if (!across.length || across.length===p.faces.length) continue
    const neighbours=new Set(p.faces.flatMap(corners))
    separate(points,p,across)
    neighbours.add(points[points.length-1])
    for (const q of neighbours) splitFans(points,q)
    return true
  }
  return false
}

/** A clamped circular cover in XY. Positive differential pressure acts
 * toward +Z. Large rotations enter the membrane strain and pressure normals.
 * Bending uses a small-slope plate approximation with a plastic moment cap.
 * Cracks follow mesh edges. Rim failure releases the boundary constraint.
 * Detached pieces have inertia but no self-contact or external air drag. */
export class Diaphragm {
  readonly stableStep:number
  readonly radius:number
  readonly thickness:number
  readonly material:Readonly<SheetMaterial>
  private readonly points:Point[]
  private readonly faces:Face[]
  private readonly rings:number
  private readonly sectors:number
  private readonly area:number
  private readonly modulus:number
  private readonly rigidity:number
  private readonly momentLimit:number
  private readonly cuts:{face:Face,angle:number}[]=[]
  private readonly seams:Seam[]=[]
  private readonly released:Point[]=[]
  private time=0
  private volume=0
  private peakStress=0
  private plasticStrain=0
  private shearDamage=0
  private tearDamage=0
  private torn=0
  private sheared=0

  constructor({radius,thickness,rings=DEFAULT_RINGS,sectors=DEFAULT_SECTORS,material}:DiaphragmOptions) {
    if (!positive(radius) || !positive(thickness) || !Number.isInteger(rings) || rings<1 ||
        !Number.isInteger(sectors) || sectors<MIN_SECTORS || sectors*rings*rings>MAX_ELEMENTS)
      throw new RangeError(BAD_GEOMETRY)
    const m=this.material=Object.freeze({...sheetAluminium,...material})
    if (![m.density,m.youngsModulus,m.yieldStress,m.shearStrength,m.fractureStrain].every(positive) ||
        !(m.poissonsRatio>-1 && m.poissonsRatio<0.5) || !(m.hardening>=0 && Number.isFinite(m.hardening)))
      throw new RangeError(BAD_MATERIAL)
    this.radius=radius
    this.thickness=thickness
    this.rings=rings
    this.sectors=sectors
    const grid=disk(radius,rings,sectors)
    this.points=grid.points
    this.faces=grid.faces
    this.area=this.faces.reduce((sum,f)=>sum+f.area,0)
    this.modulus=m.youngsModulus/(1-m.poissonsRatio*m.poissonsRatio)
    this.rigidity=this.modulus*thickness**3/12
    this.momentLimit=m.yieldStress*thickness**2/4
    let maxGradient=0
    for (const f of this.faces) {
      const {bx,by,cx,cy}=f
      maxGradient=Math.max(maxGradient,Math.hypot(bx,by),Math.hypot(cx,cy),Math.hypot(bx+cx,by+cy))
    }
    const h=1/maxGradient
    this.stableStep=Math.min(MEMBRANE_CFL*h*Math.sqrt(m.density/this.modulus),
                             BENDING_CFL*h*h*Math.sqrt(m.density*thickness/this.rigidity))
    if (!positive(this.stableStep)) throw new RangeError(BAD_GEOMETRY)
  }

  // Slots xx,yy,xy hold plastic Green strain in the rest frame. Project a
  // plane-stress trial onto the hardening von Mises surface. This radial
  // approximation gives a distinct accumulated tensile rupture criterion.
  private membrane(f:Face,pressure:number) {
    const {a,b,c,bx,by,cx,cy,area}=f, m=this.material
    const dx=b.x-a.x, dy=b.y-a.y, dz=b.z-a.z
    const ex=c.x-a.x, ey=c.y-a.y, ez=c.z-a.z
    // Form F = I + grad(displacement), keeping the resting sheet exactly
    // stress-free despite roundoff in the polar basis gradients.
    const du=dx-(b.x0-a.x0), dv=dy-(b.y0-a.y0)
    const eu=ex-(c.x0-a.x0), ev=ey-(c.y0-a.y0)
    const ux=1+du*bx+eu*cx, uy=dv*bx+ev*cx, uz=dz*bx+ez*cx
    const vx=du*by+eu*cy, vy=1+dv*by+ev*cy, vz=dz*by+ez*cy
    const xx=(ux*ux+uy*uy+uz*uz-1)/2-f.xx
    const yy=(vx*vx+vy*vy+vz*vz-1)/2-f.yy
    const xy=(ux*vx+uy*vy+uz*vz)/2-f.xy
    const sx=this.modulus*(xx+m.poissonsRatio*yy), sy=this.modulus*(yy+m.poissonsRatio*xx)
    const tau=this.modulus*(1-m.poissonsRatio)*xy
    const trial=Math.sqrt(sx*sx-sx*sy+sy*sy+3*tau*tau)
    const yieldStress=m.yieldStress+m.hardening*f.strain
    let scale=1
    if (trial>yieldStress) {
      const strain=Math.sqrt((4/3)*(xx*xx+xx*yy+yy*yy+xy*xy))
      const fraction=(trial-yieldStress)/(trial+m.hardening*strain)
      f.xx+=fraction*xx; f.yy+=fraction*yy; f.xy+=fraction*xy
      f.strain+=fraction*strain
      scale-=fraction
      this.plasticStrain=Math.max(this.plasticStrain,f.strain)
      if (sx+sy>0) {
        f.tensile+=fraction*strain
        const damage=Math.min(1,f.tensile/m.fractureStrain)
        this.tearDamage=Math.max(this.tearDamage,damage)
        a.damage=Math.max(a.damage,damage)
        b.damage=Math.max(b.damage,damage)
        c.damage=Math.max(c.damage,damage)
        if (damage>=1 && !f.split) {
          f.split=true
          this.cuts.push({face:f,angle:Math.atan2(2*tau,sx-sy)/2})
        }
      }
    }
    f.stress=trial*scale
    this.peakStress=Math.max(this.peakStress,f.stress)
    // F times the second Piola stress gives forces conjugate to motion.
    const weight=scale*area*this.thickness
    const b1=(bx*sx+by*tau)*weight, b2=(by*sy+bx*tau)*weight
    const c1=(cx*sx+cy*tau)*weight, c2=(cy*sy+cx*tau)*weight
    const fx=ux*b1+vx*b2, fy=uy*b1+vy*b2, fz=uz*b1+vz*b2
    const gx=ux*c1+vx*c2, gy=uy*c1+vy*c2, gz=uz*c1+vz*c2
    a.fx+=fx+gx; a.fy+=fy+gy; a.fz+=fz+gz
    b.fx-=fx; b.fy-=fy; b.fz-=fz
    c.fx-=gx; c.fy-=gy; c.fz-=gz
    if (a.attached) {
      // One third of current oriented area to each vertex. The same area
      // vectors measure swept volume, so pressure work is deltaP * deltaV.
      const x=(dy*ez-dz*ey)/6, y=(dz*ex-dx*ez)/6, z=(dx*ey-dy*ex)/6
      a.nx+=x; a.ny+=y; a.nz+=z
      b.nx+=x; b.ny+=y; b.nz+=z
      c.nx+=x; c.ny+=y; c.nz+=z
      a.fx+=x*pressure; a.fy+=y*pressure; a.fz+=z*pressure
      b.fx+=x*pressure; b.fy+=y*pressure; b.fz+=z*pressure
      c.fx+=x*pressure; c.fy+=y*pressure; c.fz+=z*pressure
    }
    const ab=f.ab*dz, ca=f.ca*ez, bc=f.bc*(c.z-b.z)
    a.curvature+=ab+ca; b.curvature+=bc-ab; c.curvature-=ca+bc
  }

  // Connectivity is recomputed only at fracture. Pressure stops acting on
  // a fragment as soon as it loses its last connection to the clamp.
  private reconnect() {
    this.seams.length=0
    const stack:Point[]=[]
    const edges=new Map<number,{a:Point,b:Point}>()
    const stride=this.points.length
    for (const f of this.faces) {
      const nodes=corners(f)
      for (let i=0;i<XYZ;i++) {
        const a=nodes[i], b=nodes[(i+1)%XYZ]
        const opposite=edges.get(b.origin*stride+a.origin)
        if (!opposite) { edges.set(a.origin*stride+b.origin,{a,b}); continue }
        edges.delete(b.origin*stride+a.origin)
        if (a!==opposite.b || b!==opposite.a)
          this.seams.push({a,b,c:opposite.b,d:opposite.a})
      }
    }
    for (const {a,b} of edges.values()) if (!a.rim || !b.rim)
      this.seams.push({a,b,c:{x:a.x0,y:a.y0,z:0},d:{x:b.x0,y:b.y0,z:0}})
    for (const p of this.points) {
      p.attached=p.rim>0
      if (p.attached) stack.push(p)
    }
    while (stack.length) {
      const p=stack.pop()!
      for (const f of p.faces) {
        for (const other of [f.a,f.b,f.c]) if (!other.attached) {
          other.attached=true
          stack.push(other)
        }
      }
    }
  }

  private advance(dt:number,pressure:number) {
    for (const p of this.points) {
      p.fx=p.fy=p.fz=p.nx=p.ny=p.nz=p.curvature=0
    }
    for (const f of this.faces) this.membrane(f,pressure)
    for (const p of this.points) {
      const curvature=p.curvature/p.area
      const trial=this.rigidity*(curvature-p.plasticBend)
      p.moment=p.freeEdge ? 0 : Math.max(-this.momentLimit,Math.min(this.momentLimit,trial))
      if (p.moment!==trial) p.plasticBend=curvature-p.moment/this.rigidity
    }
    for (const f of this.faces) {
      const {a,b,c}=f
      const ab=f.ab*(a.moment-b.moment), bc=f.bc*(b.moment-c.moment), ca=f.ca*(c.moment-a.moment)
      a.fz+=ab-ca; b.fz+=bc-ab; c.fz+=ca-bc
    }
    for (const p of this.points) {
      if (p.rim) {
        // Local transverse support reaction carried by this arc * thickness.
        const ratio=Math.abs(p.fz)/(p.rim*this.thickness*this.material.shearStrength)
        p.shear=Math.min(1,Math.max(p.shear,ratio))
        p.damage=Math.max(p.damage,p.shear)
        this.shearDamage=Math.max(this.shearDamage,p.shear)
        if (ratio>=1) this.released.push(p)
        continue
      }
      const inv=dt/(this.material.density*this.thickness*p.area)
      p.vx+=p.fx*inv; p.vy+=p.fy*inv; p.vz+=p.fz*inv
      p.x+=p.vx*dt; p.y+=p.vy*dt; p.z+=p.vz*dt
      this.volume+=(p.nx*p.vx+p.ny*p.vy+p.nz*p.vz)*dt
      if (!Number.isFinite(p.x+p.y+p.z)) throw new RangeError(UNSTABLE)
    }
    if (!this.cuts.length && !this.released.length) return
    // Finish both force passes and the integration with one topology.
    // A fresh opening is initially coincident and has zero vent area.
    for (const p of this.released) {
      p.rim=0; p.freeEdge=true
      this.sheared++
      splitFans(this.points,p)
    }
    for (const cut of this.cuts) if (fracture(this.points,cut.face,cut.angle)) this.torn++
    this.released.length=this.cuts.length=0
    this.reconnect()
  }

  /** Apply a constant pressure difference for this interval. Update the
   * driving gas between calls. Acoustic chamber dynamics are external. */
  step(dtSec:number,deltaPa:number):DiaphragmSample {
    const steps=Math.ceil(dtSec/this.stableStep)
    if (!(dtSec>=0 && steps<=MAX_STEPS && Number.isFinite(deltaPa))) throw new RangeError(BAD_STEP)
    for (let i=0;i<steps;i++) this.advance(dtSec/steps,deltaPa)
    this.time+=dtSec
    return this.sample()
  }

  /** A snapshot between completed steps. Force, normal and curvature
   * accumulators are cleared on every step. The split topology and plastic
   * history cannot be recovered from the rendered surface. */
  checkpoint() {
    const {radius,thickness,rings,sectors,material,time,volume,peakStress,plasticStrain,
      shearDamage,tearDamage,torn,sheared}=this
    const nodes=new Float64Array(this.points.length*POINT_WIDTH)
    const elements=new Float64Array(this.faces.length*FACE_WIDTH)
    let i=0
    for (const p of this.points) {
      nodes[i++]=p.origin
      for (const key of POINT_STATE) nodes[i++]=p[key]
      nodes[i++]=Number(p.freeEdge)
    }
    i=0
    for (const f of this.faces) {
      elements[i++]=f.a.id; elements[i++]=f.b.id; elements[i++]=f.c.id
      for (const key of FACE_STATE) elements[i++]=f[key]
      elements[i++]=Number(f.split)
    }
    return Object.freeze({
      bytes:CHECKPOINT_OVERHEAD+nodes.byteLength+elements.byteLength,
      restore() {
        const copy=new Diaphragm({radius,thickness,rings,sectors,material})
        Object.assign(copy,{time,volume,peakStress,plasticStrain,shearDamage,tearDamage,torn,sheared})
        const points=copy.points
        let cursor=0
        for (let id=0;cursor<nodes.length;id++) {
          // A split node has the same reference position as its parent.
          const source=nodes[cursor++]
          if (id===points.length) {
            const origin=points[source]
            points.push(new Point(id,origin.x0,origin.y0))
          }
          const p=points[id]
          p.origin=source
          for (const key of POINT_STATE) p[key]=nodes[cursor++]
          p.freeEdge=!!nodes[cursor++]
          p.faces.length=0
        }
        cursor=0
        for (const f of copy.faces) {
          f.a=points[elements[cursor++]]
          f.b=points[elements[cursor++]]
          f.c=points[elements[cursor++]]
          for (const key of FACE_STATE) f[key]=elements[cursor++]
          f.split=!!elements[cursor++]
          for (const p of corners(f)) p.faces.push(f)
        }
        copy.reconnect()
        return copy
      },
    })
  }

  sample():DiaphragmSample {
    let aperture=0, maxZ=-Infinity, speedSquared=0
    for (const p of this.points) {
      maxZ=Math.max(maxZ,p.z)
      speedSquared=Math.max(speedSquared,p.vx*p.vx+p.vy*p.vy+p.vz*p.vz)
    }
    for (const {a,b,c,d} of this.seams) aperture+=curtain(a,b,c)+curtain(c,b,d)
    const openingArea=Math.min(this.area,aperture)
    return {time:this.time,centerZ:this.points[0].z,maxZ,maxSpeed:Math.sqrt(speedSquared),openingArea,volume:this.volume,
            peakStress:this.peakStress,plasticStrain:this.plasticStrain,
            shearDamage:this.shearDamage,tearDamage:this.tearDamage,torn:this.torn,sheared:this.sheared}
  }

  /** Independent arrays for animation snapshots. Vertices are interleaved
   * XYZ in metres. Triangle indices are counterclockwise in the rest pose. */
  mesh():DiaphragmMesh {
    const vertices=new Float32Array(this.points.length*XYZ), damage=new Float32Array(this.points.length)
    const triangles=new Uint32Array(this.faces.length*XYZ)
    const velocities=new Float32Array(vertices.length), masses=new Float64Array(damage.length)
    const stress=new Float32Array(damage.length)
    for (const p of this.points) {
      vertices[XYZ*p.id]=p.x; vertices[XYZ*p.id+1]=p.y; vertices[XYZ*p.id+2]=p.z
      velocities[XYZ*p.id]=p.vx; velocities[XYZ*p.id+1]=p.vy; velocities[XYZ*p.id+2]=p.vz
      masses[p.id]=this.material.density*this.thickness*p.area
      stress[p.id]=p.faces.reduce((sum,f)=>sum+f.stress*f.area,0)/(XYZ*p.area)
      damage[p.id]=p.damage
    }
    let i=0
    for (const f of this.faces) {
      triangles[i++]=f.a.id; triangles[i++]=f.b.id; triangles[i++]=f.c.id
    }
    return {vertices,triangles,damage,velocities,masses,stress}
  }
}
