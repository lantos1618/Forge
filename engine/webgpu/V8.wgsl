// Coupled uniform-grid V8. Same SI units and per-degree trace as v8_kernels.inc.
// Dispatch control then sweep. Dispatch boundaries synchronize the workgroups.
const pi = 3.141592653589793;
const degree = pi / 180.0;
override freeRunning:bool = false;
const ambient = 100000.0;
const e0 = 250000.0;
struct Cell { q:vec4f, energy:f32, pressure:f32, sound:f32, inverse:f32 }
struct Transfer { q:vec4f, energy:f32 }
struct Ports { data:array<f32,60>, indices:array<u32> }
struct Drive {
  bore:f32, stroke:f32, rod:f32, clearance:f32, inertia:f32, pistonKg:f32, rodKg:f32, duration:f32,
  port:f32, stem:f32, lift:f32, discharge:f32, throttle:f32, load:f32, heat:f32, ignition:f32,
  offsets:array<f32,8>, sparkEnabled:f32, mode:f32, distance:f32, driveRpm:f32,
}
struct Cylinder {
  mass:f32, energy:f32, fresh:f32, fuel:f32, ignition:f32, armed:f32, fired:f32, enabled:f32,
  burn:f32, spark:f32, intake:f32, exhaust:f32, jet:f32, heat:f32, enthalpy:f32, work:f32,
}
struct State {
  drive:Drive, angle:f32, omega:f32, kinetic:f32, sliding:f32, cylinders:array<Cylinder,8>,
  // Words 160..167, then 168..171 for readback. See WebGPUWorker.ts.
  dx:f32, volume:f32, density:f32, durationMs:f32, maxSteps:u32, workLimit:u32, groups:u32, cells:u32,
  status:u32, steps:u32, words:u32, substeps:u32,
  peaks:array<f32,32>, ratio:f32, dt:f32, intervals:u32, n:u32, left:f32, elapsed:f32, correction:f32,
  step:f32, imposed:f32, loss:f32, torque:f32,
  setup:u32, h:f32, work:array<vec4f,8>,
  charges:array<vec4f,8>, delta:array<vec4f,8>, volumes:array<vec4f,8>, valves:array<Transfer,8>,
}
@group(0) @binding(0) var<storage,read> src:array<Cell>;
@group(0) @binding(1) var<storage,read_write> dst:array<Cell>;
@group(0) @binding(2) var<storage,read> links:array<i32>;
@group(0) @binding(3) var<storage,read> ports:Ports;
@group(0) @binding(4) var<storage,read_write> s:State;
@group(0) @binding(5) var<storage,read_write> trace:array<f32>;
@group(0) @binding(6) var<storage,read_write> exported:array<vec2f>;

fn portAxis(i:u32)->vec4f {
  let j=6u*i;
  return vec4f(ports.data[j],ports.data[j+1],ports.data[j+2],ports.data[j+3]);
}
fn portCount(i:u32)->u32 { return u32(ports.data[i*6+5]); }
fn portCell(i:u32,k:u32)->u32 { return ports.indices[u32(ports.data[i*6+4])+k]; }
fn wrapCycle(a:f32)->f32 { return select(select(a,a-720,a>=720),a+720,a<0); }
fn slider(angle:f32)->vec2f {
  let r=s.drive.stroke*0.5;
  let theta=angle*degree;
  let x=r*sin(theta);
  let reach=sqrt(s.drive.rod*s.drive.rod-x*x);
  let slope=x*(1+r*cos(theta)/reach);
  let descent=r*(1-cos(theta))+x*x/(s.drive.rod+reach);
  return vec2f(pi*0.25*s.drive.bore*s.drive.bore*(s.drive.clearance+descent),
    s.drive.pistonKg*slope*slope+s.drive.rodKg*(r*r+x*slope+slope*slope)/3);
}
fn gasWork(step:f32)->f32 {
  var total=0.0;
  for (var i=0u;i<8;i++) {
    let p=s.angle-s.drive.offsets[i];
    let v0=slider(p).x;
    let v1=slider(p+step).x;
    total+=s.cylinders[i].energy*(1-pow(v0/v1,0.4))-ambient*(v1-v0);
  }
  return total;
}
fn curtain(angle:f32,opening:f32)->f32 {
  let lift=sin(pi*angle/s.drive.duration);
  let r=s.drive.port;
  return pi*s.drive.discharge*min(2*r*s.drive.lift*lift*lift,(r*r-s.drive.stem*s.drive.stem)*opening);
}
fn inlet(mass:f32,energy:f32,volume:f32,area:f32)->vec2f {
  let p=0.4*energy/volume;
  let high=max(p,ambient);
  let ratio=max(0.5282817877,min(p,ambient)/high);
  let rt=select(287.05*298.15,p*volume/mass,p>ambient);
  var kg=area*s.dt*high*sqrt(7*pow(ratio,10.0/7)*max(0.0,1-pow(ratio,2.0/7))/rt);
  if (p>ambient) {
    let remaining=max(1-kg/mass,pow(ambient/p,5.0/7));
    return vec2f(mass*remaining,energy*pow(remaining,1.4));
  }
  let h=3.5*rt;
  kg=min(kg,max(0.0,e0*volume-energy)/h);
  return vec2f(mass+kg,energy+h*kg);
}
fn finishCharge(i:u32,phase:f32)->Cylinder {
  var c=s.cylinders[i];
  let compressed=s.charges[i].y;
  let mid=s.charges[i].z;
  let previous=phase-s.step;
  let middle=wrapCycle(phase-s.step*0.5);
  let duration=s.drive.duration;
  if (s.step>0 && phase>0 && previous<=0) {
    c.fresh=0; c.armed=1; c.fired=0; c.burn=0;
  }
  if (s.step<0 && (middle>720-duration || (middle<duration && c.fired!=0))) { c.armed=0; }
  if (s.step>0 && phase>=duration && previous<duration && c.armed!=0) {
    c.fuel=s.drive.heat;
    c.ignition=s.drive.ignition;
    c.enabled=s.drive.sparkEnabled;
    c.fired=0; c.burn=0;
  }
  c.spark=select(0.0,1.0,s.step>0 && c.enabled!=0 && c.armed!=0 && c.fired==0 &&
                 phase>=c.ignition && previous<c.ignition);
  if (c.spark!=0) { c.fired=1; }
  c.intake=0; c.exhaust=0; c.jet=0; c.heat=0; c.enthalpy=0;
  var halfEnergy=compressed;
  if (middle>=duration && middle<=720-duration) {
    let since=min(46.0,phase-c.ignition);
    if (s.step>0 && c.armed!=0 && c.fired!=0 && since>c.burn) {
      let energy=min(c.fuel,1.2e6*c.fresh);
      c.heat=energy*0.5*(cos(pi/46*c.burn)-cos(pi/46*since));
      c.burn=since;
      halfEnergy+=c.heat;
    }
  } else if (middle<duration) {
    let opening=1-cos(0.5*pi*s.drive.throttle);
    let next=inlet(c.mass,compressed,mid,curtain(middle,opening));
    c.intake=next.x-c.mass;
    c.fresh=select(c.fresh*next.x/c.mass,c.fresh+c.intake,c.intake>=0);
    c.mass=next.x; halfEnergy=next.y;
    c.enthalpy=halfEnergy-compressed;
  } else {
    let transfer=s.delta[i];
    c.exhaust=transfer.x; c.jet=transfer.z;
    c.mass-=transfer.x; c.enthalpy=-transfer.y;
    halfEnergy-=transfer.y;
  }
  let end=halfEnergy*pow(mid/s.volumes[i].z,0.4);
  c.work=(c.energy-compressed)+(halfEnergy-end);
  c.energy=end;
  return c;
}
fn sampleBanks() {
  for (var bank=0u;bank<2;bank++) {
    let port=8+bank;
    let axis=portAxis(port);
    let count=portCount(port);
    var sum=vec2f();
    for (var j=0u;j<count;j++) {
      let c=src[portCell(port,j)];
      sum+=vec2f(c.pressure,dot(c.q.xyz,axis.xyz)*c.inverse);
    }
    let offset=s.words+145+4*s.n+bank*2;
    trace[offset]=sum.x/f32(count);
    trace[offset+1]=sum.y*axis.w/f32(count);
  }
}

// The shaft may be free, hand-driven, coasting, constrained by an angle
// handle, or slowly rotating near rest. Keep the native torque limits.
fn startDegree() {
  let mode=select(s.drive.mode,0.0,freeRunning);
  if (s.steps>=s.maxSteps || s.substeps>=s.workLimit || (mode==0 && s.omega<2)) {
    s.status=1; return;
  }
  var dt=0.002;
  var step=1.0;
  s.imposed=0; s.loss=0; s.torque=0;
  if (mode==1) {
    let speed=s.drive.driveRpm*pi/30;
    step=0;
    if (s.drive.distance*speed>0 && abs(s.drive.distance)>=1e-9) {
      s.imposed=speed;
      step=sign(speed)*min(abs(s.drive.distance),min(1.0,abs(speed)*dt/degree));
      dt=step*degree/speed;
      s.drive.distance-=step;
    }
  } else if (mode==2) {
    let detent=sign(s.omega);
    if (abs(s.omega)*dt>=degree) {
      dt=degree/abs(s.omega);
      step=detent;
    } else { step=s.omega*dt/degree; }
    if (s.omega!=0 && s.kinetic<=1200*degree &&
        (s.kinetic+gasWork(detent)<=0 || (step!=detent && s.kinetic+gasWork(step)<=0))) {
      s.loss=s.kinetic; s.kinetic=0; step=0;
    }
  } else if (mode>=3) {
    if (s.omega<0) { s.loss=s.kinetic; s.omega=0; s.kinetic=0; }
    var gas=0.0;
    if (s.omega==0) { gas=gasWork(1)/degree; }
    if (mode==3) {
      var error=s.drive.distance%360.0;
      if (error>180) { error-=360; }
      if (error< -180) { error+=360; }
      s.torque=clamp(select(2600*error*degree-16*s.omega,-gas,s.omega==0 && abs(error)<0.5),-1200.0,1200.0);
    }
    if (s.omega>0) { dt=degree/s.omega; }
    else if (gas+s.torque<=0.01) { step=0; dt=1.0/240; }
    else {
      var inertia=s.drive.inertia;
      for (var j=0u;j<8;j++) { inertia+=slider(s.angle-s.drive.offsets[j]).y; }
      dt=sqrt(2*degree*inertia/(gas+s.torque));
    }
    if (dt>0.04) { s.status=1; return; }
    s.drive.distance-=step;
  } else { dt=degree/s.omega; }
  s.intervals=max(1u,u32(ceil(dt*48000)));
  if (s.words+145+4*(s.intervals+1)>arrayLength(&trace)) { s.status=1; return; }
  s.step=step; s.dt=dt; s.n=0;
  s.angle=wrapCycle(s.angle+step);
  s.setup=1;
}

fn startCylinder(i:u32) {
    let step=s.step;
    let phase=wrapCycle(s.angle-s.drive.offsets[i]);
    let middle=wrapCycle(phase-step*0.5);
    let crank=select(phase,phase-360,phase>=360);
    let begin=slider(crank-step);
    let mid=slider(crank-step*0.5).x;
    s.volumes[i]=vec4f(begin,slider(crank));
    let t=middle-(720-s.drive.duration);
    var area=0.0;
    if (t>0) { area=curtain(t,1); }
    s.charges[i]=vec4f(s.cylinders[i].mass,s.cylinders[i].energy*pow(begin.x/mid,0.4),mid,area);
    s.delta[i]=vec4f();
}

fn finishCylinder(i:u32) {
    let mode=select(s.drive.mode,0.0,freeRunning);
    let v=s.volumes[i];
    let phase=wrapCycle(s.angle-s.drive.offsets[i]);
    let c=finishCharge(i,phase);
    if (!(c.mass>0 && c.energy>0 && c.energy<1e30)) { s.work[i]=vec4f(-1e32); return; }
    s.cylinders[i]=c;
    var hold=0.0;
    if (mode==1 && s.step==0) {
      let r=0.5*s.drive.stroke;
      let x=r*sin(phase*degree);
      let slope=x*(1+r*cos(phase*degree)/sqrt(s.drive.rod*s.drive.rod-x*x));
      hold= -(0.4*c.energy/v.z-ambient)*pi*0.25*s.drive.bore*s.drive.bore*slope;
    }
    s.work[i]=vec4f(c.work-ambient*(v.z-v.x),v.y,v.w,hold);
    let row=s.words+8+i*16;
    trace[row]=c.mass; trace[row+1]=c.energy; trace[row+2]=c.fresh; trace[row+3]=c.fuel;
    trace[row+4]=c.ignition; trace[row+5]=c.armed; trace[row+6]=c.fired; trace[row+7]=c.enabled;
    trace[row+8]=c.burn; trace[row+9]=c.spark; trace[row+10]=c.intake; trace[row+11]=c.exhaust;
    trace[row+12]=c.jet; trace[row+13]=c.heat; trace[row+14]=c.enthalpy; trace[row+15]=c.work;
    trace[s.words+136+i]=ambient+gather(i).x/f32(portCount(i));
}

fn finishDegree() {
  let mode=select(s.drive.mode,0.0,freeRunning);
  var net=vec4f();
  for (var i=0u;i<8;i++) { net+=s.work[i]; }
  if (net.x< -1e30) { s.status=2; return; }
  var available=s.kinetic+net.x;
  let inertia=s.drive.inertia+net.z;
  let reference=3200.0*pi/30;
  let drag=s.drive.load/(reference*reference);
  let rotation=s.step*degree;
  var grip=s.torque;
  var applied=0.0;
  if (mode==3 && s.step!=0) {
    applied=max(-available,grip*degree);
    grip=applied/degree; available+=applied;
  }
  let fraction=4*drag*abs(rotation)/(s.drive.inertia+net.y+inertia);
  var brake=available*select(1-exp(-fraction),fraction*(1-fraction*(0.5-fraction/6)),fraction<0.01);
  s.kinetic=available-brake;
  s.omega=sign(s.step)*sqrt(max(0.0,2*s.kinetic/inertia));
  if (mode==1) {
    s.omega=s.imposed;
    s.kinetic=0.5*inertia*s.omega*s.omega;
    brake=drag*s.omega*abs(s.omega)*rotation;
    if (rotation!=0) {
      applied=s.kinetic-available+brake; grip=applied/rotation;
    } else { s.loss+=available; grip=net.w; }
  }
  if (mode==3 && applied>1200*degree) { s.kinetic=-1; }
  if (!(abs(s.kinetic)<1e30)) { s.status=2; return; }
  if (mode==3 && s.step!=0 && s.sliding!=0 && s.omega==0) { s.drive.distance=0; s.sliding=0; }
  let p=s.words;
  if (s.step!=0 && ((mode==3 && s.kinetic<0) || (mode!=3 && mode!=1 && s.kinetic<=0))) {
    trace[p]=0; s.words++; s.status=1; return;
  }
  trace[p]=s.dt; trace[p+1]=s.omega; trace[p+2]=s.kinetic; trace[p+3]=brake;
  trace[p+4]=s.step; trace[p+5]=grip; trace[p+6]=applied; trace[p+7]=s.loss;
  trace[p+144]=f32(s.intervals+1);
  s.words+=145+4*(s.intervals+1);
  s.steps++;
  let add=s.dt*1000-s.correction;
  let next=s.elapsed+add;
  s.correction=(next-s.elapsed)-add;
  s.elapsed=next;
  if (next>=s.durationMs) { s.status=1; }
}

fn advanceClock() {
  s.setup=0;
  var bound=sqrt(1.4*ambient/s.density);
  for (var g=0u;g<s.groups;g++) { bound=max(bound,s.peaks[g]); }
  if (bound>0.76*s.dx/3e-12 || s.substeps>=65536) { s.status=2; return; }
  if (s.left<=0) {
    if (s.dt!=0) {
      sampleBanks();
      if (s.n==s.intervals) { finishDegree(); s.dt=0; }
      if (s.status!=0) { return; }
    }
    if (s.dt==0) {
      startDegree();
      if (s.status!=0) { return; }
      sampleBanks();
    }
    s.left=s.dt/f32(s.intervals);
    s.n++;
  }
  let h=min(s.left,0.76*s.dx/(3*bound));
  s.ratio=h/s.dx;
  s.left-=h;
  s.h=h;
  s.substeps++;
}

// Each cylinder owns one lane. Finish all eight charges before reducing
// their work into the shared shaft, then feed the new timestep to each valve.
@compute @workgroup_size(8)
fn control(@builtin(local_invocation_index) i:u32) {
  if (s.status==0 && s.left<=0 && s.dt!=0 && s.n==s.intervals) { finishCylinder(i); }
  storageBarrier();
  if (i==0 && s.status==0) { advanceClock(); }
  storageBarrier();
  if (s.status==0) {
    if (s.setup!=0) { startCylinder(i); }
    exchange(i,s.h);
  }
}
