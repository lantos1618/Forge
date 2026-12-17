// Executed only in the isolated compiler worker. Signal expressions are evaluated
// from the current source on every successful edit. Swift receives plain records.
const watts = n=>n, mps2 = n=>n, m = metres
const Backend = {Metal:"metal"}, Axis = {Y:"y", Z:"z"}, Joint = {Axle:"axle"}
const View=Object.freeze({Model:"3d",Section:"section"}), Plane=Object.freeze({XY:"XY"})
const FlowSolver=Object.freeze({Planar:"planar", Local3D:"planar+annular3d", Volume3D:"3d"})
const Resolver = {Mechanics:"mechanics", Contact:"contact", Thermal:"thermal", PhaseChange:"phase"}
const __validID = /^[a-zA-Z_][a-zA-Z_0-9]*$/
const __limits = Object.freeze({bodies:64, pathLength:220, assemblies:1024})
const __defaults = Object.freeze({
  friction:0.45, dynamicRatio:0.8, sliderHeadroom:2, kelvin:298.15, gravity:9.81,
  oxygenFraction:0.23, usPerSecond:1e6, initialTicks:16, sectionTicks:64
})
const __friction = Object.freeze({Rubber:0.85, Concrete:0.65, Steel:0.4, Delrin:0.2})
const __bodyUnits = Object.freeze({mass:"kg", volume:"mm³", inertia:"kg·m²", temperature:"K", liquidFraction:"%", height:"mm"})
const __Kind = Object.freeze({
  Slider:"slider", Input:"input", Feature:"feature", Solid:"solid",
  Room:"room", Heater:"heater", Gauge:"gauge", Graph:"graph",
  Button:"button", Air:"air", Assembly:"assembly", Turn:"turn",
  Fill:"fill", Generator:"generator", Annulus:"annulus", Physical:"physical"
})
const __Shape = Object.freeze({
  Rect:"rect", Circle:"circle", Turned:"turned", Polygon:"polygon",
  Bore:"bore", Disk:"disk", Cut:"cut", Box:"box"
})
const __Field = Object.freeze({
  Annulus:"annulus", Flux:"flux", LipOpening:"lipOpening", LipFlow:"lipFlow", Shear:"shear",
  AnnulusFlow:"annulusFlow", Refill:"refill", Pressure:"pressure"
})
const __Type = Object.freeze({
  Number:"number", Function:"function", Object:"object", String:"string"
})
const __labels = Object.freeze({
  megaPascal: "MPa",
  bodyPrefix: "Body",
  readingPrefix: "Reading",
  massField: "mass",
  massLabel: "Mass",
  manualAction: "manual",
  autoRate: "auto",
  openWorld: "open",
  root: "",
  separator: ".",
  ambient: "OtherGas",
})
const __error = Object.freeze({
  dimension: "Expected a finite dimension",
  positive: "Dimensions and density must be positive",
  friction: "Use static friction ≥ dynamic friction ≥ 0",
  restitution: "Restitution must be in 0…1",
  cut: "Use one centred through-cut strictly inside the profile",
  revolution: "Revolve a rectangle about Y with a nonnegative inner radius",
  axis: "Use a Z axle",
  depth: "Use a centred through-cut at least as deep as the solid",
  duplicateEngine: "Declare one engine per file",
  viewport: "Choose an XY section and a supported view",
  duplicateScene: "Call scene once",
  backend: "Use Metal rendering",
  createEngine: "Use createEngine() and engine.scene([...])",
  scene: "Provide one physical scene per design",
  range: " needs a unique name and a range containing its default",
  probes: "Use measure() for section probes",
  domain: "Section features require a domain",
  attached: "Body already attached. Use a factory for multiple instances.",
  bodyLimit: "Use at most 64 bodies",
  material: "Each solid needs a material",
  bodyName: "Give each body a unique identifier",
  axle: "An axle takes a free circular child. Its centre is placed by the anchor.",
  node: "Expected a solid, a heater or one atmosphere",
  empty: "Add at least one physical body",
  heater: "Attach nonnegative heating power to an aluminium body in the scene",
  thermal: "Aluminium heating requires Thermal and PhaseChange",
  contact: "Contact requires Mechanics",
  measurement: "Measure the body instance passed to scene",
  name: "Invalid name ",
  path: "Duplicate or excessive assembly ",
  polygon: "Polygon cuts are unsupported",
  generator: "Use one generator",
  annulus: "Use one annular region",
  domainNodes: "A domain needs section assemblies and free air",
  solver: "Match the solver to the section. Local3D requires annulus().",
})

function __number(v) {
  const n = typeof v === __Type.Number ? v : v?.value
  if (!Number.isFinite(n)) throw Error(__error.dimension)
  return n
}
function __positive(v) {
  const n=__number(v)
  if (!(n>0)) throw Error(__error.positive)
  return n
}
function __signal(value) {
  return {
    value:__number(value),
    mul:x=>__signal(value*__number(x)), div:x=>__signal(value/__number(x)),
    add:x=>__signal(value+__number(x)), sub:x=>__signal(value-__number(x))
  }
}
function __slider(value,unit,key,row,start,end) {
  return Object.assign(__signal(value), {
    kind:__Kind.Slider,unit,key,row,start,end,lo:Math.min(0,value),hi:Math.max(1,value*__defaults.sliderHeadroom),
    range(a,b){this.lo=__number(a);this.hi=__number(b);return this},
    step(n){this.increment=__positive(n);return this},
    label(text){this.title=text;return this}
  })
}
function material(base) {
  const mu = __friction[base.name] ?? __defaults.friction
  return {
    ...base, staticMu:base.staticMu??mu, dynamicMu:base.dynamicMu??mu*__defaults.dynamicRatio, bounce:base.bounce??0,
    friction(f){
      const [a,b] = typeof f===__Type.Number ? [f,f] : [f.static,f.dynamic]
      if (!(__number(a)>=__number(b) && b>=0)) throw Error(__error.friction)
      return material({...this,staticMu:a,dynamicMu:b})
    },
    restitution(n){
      if (!(__number(n)>=0 && n<=1)) throw Error(__error.restitution)
      return material({...this,bounce:n})
    }
  }
}
function __profile(shape,w,h,mat,hole) {
  return {shape,w:__positive(w),h:__positive(h),mat,hole,
    at(x,y){return {name:id=>({kind:__Kind.Feature,id,shape,w:this.w,h:this.h,x,y})}},
    material(value){return __profile(shape,w,h,value,hole)},
    subtract(tool){
      if (hole || tool.hole || tool.w>=this.w || tool.h>=this.h)
        throw Error(__error.cut)
      return __profile(shape,w,h,mat,{shape:tool.shape,w:tool.w,h:tool.h})
    },
    extrude(depth){return __solid(this,__positive(depth))},
    revolve(axis,inner=0){
      const r=__number(inner)
      if (axis!==Axis.Y || shape!==__Shape.Rect || hole || r<0) throw Error(__error.revolution)
      return __solid(this,2*(r+this.w),{inner:r})
    }
  }
}
function rectangle(...args) {
  const mat=args.length===3 ? args.shift():undefined
  return __profile(__Shape.Rect,args[0],args[1],mat)
}
function square(...args) {return rectangle(...args,args[args.length-1])}
function circle(...args) {
  const d=__positive(args.pop())*2
  return __profile(__Shape.Circle,d,d,args[0])
}
function __solid(profile,depth,turn,properties={}) {
  const withProps = p=>__solid(profile,depth,turn,{...properties,...p})
  const item = {kind:__Kind.Solid, profile,depth,turn,props:properties,
    material:mat=>__solid(profile.material(mat),depth,turn,properties),
    fixed:()=>withProps({fixed:true}), draggable:()=>withProps({drag:true}),
    name:id=>withProps({id}), position:(x,y)=>withProps({x:__number(x),y:__number(y)}),
    joint(type,child,{anchor,axis=Axis.Z}){
      if (type!==Joint.Axle || axis!==Axis.Z) throw Error(__error.axis)
      return withProps({joints:[...properties.joints??[],{child,x:__number(anchor[0]),y:__number(anchor[1])}]})
    },
    subtract(tool) {
      if(turn || tool.turn || tool.depth<depth || Object.keys(tool.props).length)
        throw Error(__error.depth)
      return __solid(profile.subtract(tool.profile),depth,undefined,properties)
    }
  }
  for(const [field,unit] of Object.entries(__bodyUnits))
    Object.defineProperty(item,field,{get:()=>({body:item,field,unit})})
  return item
}
function physical(spec) {
  if(!spec) return {geometry:g=>g}
  return spec.geometry.material(spec.material)
}
function atmosphere({temperature=__defaults.kelvin,pressure=atm(1)}={}) {
  return {kind:__Kind.Room,temperature:__positive(temperature),pressure:__positive(pressure)}
}
function heatSource(power) {return {attach:body=>({kind:__Kind.Heater,body,power:__number(power)})}}
function gauge(output) {
  return {kind:__Kind.Gauge,output,label(text){this.title=text;return this},unit(unit){this.units=unit;return this}}
}
function graph(output) {
  return {...gauge(output),kind:__Kind.Graph,history(time){this.window=__positive(time)/__defaults.usPerSecond;return this}}
}

let __physicalEngine
function createEngine() {
  if(__physicalEngine) throw Error(__error.duplicateEngine)
  return __physicalEngine = {
    controls:[], extras:[], gravityValue:__defaults.gravity,
    add(...nodes){this.extras.push(...nodes);return this},
    view({mode,plane,z}){
      if(plane!==Plane.XY || !Object.values(View).includes(mode)) throw Error(__error.viewport)
      engineSettings.mode=mode
      engineSettings.z=__number(z)
      return this
    },
    domain(spec){this.world=spec;return this},
    measure(probes){this.probes={...this.probes,...probes};return this},
    register(...items){this.controls.push(...items);return this},
    scene(nodes){if(this.nodes)throw Error(__error.duplicateScene);this.nodes=nodes;return this},
    backend(value){if(value!==Backend.Metal)throw Error(__error.backend);return this},
    gravity(g){this.gravityValue=__number(g);return this},
    resolvers(...modes){this.modes=modes;return this},
    play(){engineSettings.playing=true;return this},
    pause(){engineSettings.playing=false;return this}
  }
}
function __finishPhysical() {
  const engine=__physicalEngine
  if(!engine)throw Error(__error.createEngine)
  if(!engine.nodes || engineSettings.device || engineSettings.slides) throw Error(__error.scene)
  const keys=new Set(), readings=[]
  for(const control of new Set(engine.controls)){
    if(control.kind===__Kind.Slider){
      const {start,end,unit,value,lo,hi,increment,row}=control
      const key=control.key||__Kind.Input+(keys.size+1)
      if(keys.has(key) || !(lo<hi && value>=lo && value<=hi))throw Error(key+__error.range)
      keys.add(key)
      // Preserve MPa for material stiffness controls while the solver uses bar.
      const scale=unit===__labels.megaPascal?MPa(1):1
      rows.push({row,id:key,kind:__Kind.Input,values:[value/scale,lo/scale,hi/scale]})
      ;(engineSettings.defaults??={})[key]=[start,end]
      ;(engineSettings.units??={})[key]=unit
      ;(engineSettings.titles??={})[key]=control.title??key
      if(increment)(engineSettings.increments??={})[key]=increment/scale
    } else if(control.kind===__Kind.Button) {
      ;(engineSettings.actions??=[]).push(control.spec)
    } else readings.push(control)
  }
  if(engine.world) {
    if(readings.length)throw Error(__error.probes)
    return __compileSection(engine)
  }
  if(engine.extras.length || engine.probes)throw Error(__error.domain)
  const bodies=[], indices=new Map(), seen=new Set()
  let room
  const heaters=[]
  function mount(body,parent=-1,ax=0,ay=0){
    if(indices.has(body))throw Error(__error.attached)
    if(bodies.length>=__limits.bodies)throw Error(__error.bodyLimit)
    const {profile:p,depth,turn,props}=body
    if(!p?.mat)throw Error(__error.material)
    const mat=material(p.mat)
    const id=props.id??__labels.bodyPrefix+(bodies.length+1)
    if(!__validID.test(id)||seen.has(id))throw Error(__error.bodyName)
    if(parent>=0 && (props.fixed||props.x!==undefined||p.shape!==__Shape.Circle||props.joints))
      throw Error(__error.axle)
    const entry={id,shape:turn?__Shape.Turned:p.shape,w:turn?depth:p.w,h:p.h,depth,hole:p.hole,inner:turn?.inner??0,
      density:__positive(mat.density),material:mat.name,mu:mat.dynamicMu,staticMu:mat.staticMu,bounce:mat.bounce,
      x:props.x??0,y:props.y??0,fixed:!!props.fixed,drag:!!props.drag,parent,ax,ay,power:0}
    const index=bodies.length
    seen.add(id); indices.set(body,index);bodies.push(entry)
    for(const j of props.joints??[])mount(j.child,index,j.x,j.y)
  }
  for(const n of engine.nodes){
    if(n.kind===__Kind.Solid)mount(n)
    else if(n.kind===__Kind.Heater)heaters.push(n)
    else if(n.kind===__Kind.Room && !room)room=n
    else throw Error(__error.node)
  }
  if(!bodies.length)throw Error(__error.empty)
  const modes=engine.modes??Object.values(Resolver)
  for(const h of heaters){
    const b=bodies[indices.get(h.body)]
    if(!b || b.material!==Materials.Aluminium.name || h.power<0)throw Error(__error.heater)
    if(!modes.includes(Resolver.Thermal)||!modes.includes(Resolver.PhaseChange))throw Error(__error.thermal)
    b.power+=h.power
  }
  if(modes.includes(Resolver.Contact)&&!modes.includes(Resolver.Mechanics))throw Error(__error.contact)
  const signals=[]
  for (const control of readings) {
      const {body,field,unit}=control.output
      const index=indices.get(body)
      if(index===undefined)throw Error(__error.measurement)
      signals.push({name:__labels.readingPrefix+(signals.length+1),field:__Kind.Physical,item:index,property:field,
        title:control.title??field[0].toUpperCase()+field.slice(1),displayUnit:control.units??unit,
        plot:control.kind===__Kind.Graph,window:control.window})
  }
  if(!signals.length)signals.push({name:__labels.massLabel,field:__Kind.Physical,item:0,property:__labels.massField,title:__labels.massLabel,displayUnit:__bodyUnits.mass,plot:false})
  engineSettings.signals=signals
  engineSettings.rate=__defaults.initialTicks
  engineSettings.vectors=false
  engineSettings.device={kind:__Kind.Physical,scene:{bodies,gravity:engine.gravityValue,
    temperature:room?.temperature??__defaults.kelvin,pressure:room?.pressure??atm(1),
    mechanics:modes.includes(Resolver.Mechanics),contact:modes.includes(Resolver.Contact)}}
}

// Section nodes share the same dimension and input types as free solids.
const polygon = points=>({name:id=>({kind:__Kind.Feature,id,shape:__Shape.Polygon,points})})
const button = (label,key,target)=>({kind:__Kind.Button,spec:{label,key,action:__labels.manualAction,target}})
const flux = line=>({...line,field:__Field.Flux})
const lipOpening = region=>({region,field:__Field.LipOpening})
const lipFlow = region=>({region,field:__Field.LipFlow})
const shearOffset = region=>({region,field:__Field.Shear})
const annulusPressure = region=>({region,field:__Field.Annulus})
const annulusFlow = ()=>({field:__Field.AnnulusFlow})
const refillRate = ()=>({field:__Field.Refill})
const freeAir = (x,y)=>({kind:__Kind.Air,x,y})
const assembly = id=>__assembly(0,id)
const slide = (id,travel)=>__assembly(0,id,{travel})
function __assembly(row,id,props={}) {
  const withProps = p=>__assembly(row,id,{...props,...p})
  const append = (...items)=>withProps({items:[...props.items??[],...items]})
  return {kind:__Kind.Assembly,row,id,...props,
    at:(x,y)=>withProps({x,y}),
    add:append,
    subtract:(...items)=>append(...items.map(item=>({...item,cut:true}))),
    revolve:(axis,options={})=>append({kind:__Kind.Turn,axis,...options}),
    fill:(id,spec)=>append({kind:__Kind.Fill,id,spec}),
    generator:(id,spec)=>append({kind:__Kind.Generator,id,spec}),
    annulus:spec=>append({kind:__Kind.Annulus,spec})
  }
}
function __values(item){
  if(typeof item===__Type.Number || typeof item?.mul===__Type.Function)return __number(item)
  if(item && typeof item===__Type.Object)
    return Object.fromEntries(Object.entries(item).map(([k,v])=>[k,__values(v)]))
  return item
}
function __compileSection(engine) {
  const cfg=engineSettings
  const {width,height,depth,resolution,sponge,freeAirLOD,stepsPerTick=__defaults.sectionTicks}=engine.world
  Object.assign(cfg,{pitch:resolution,domain:[width,height],sectionDepth:depth,sponge,freeAirLOD,
    rate:stepsPerTick===__labels.autoRate?__defaults.initialTicks:stepsPerTick,adaptive:stepsPerTick===__labels.autoRate,boundaries:__labels.openWorld,field:__Field.Pressure,vectors:true,slides:[],fills:[],turns:[]})
  cfg.signals=Object.entries(engine.probes??{}).map(([name,g])=>({name,...__values(g)}))
  const paths=new Set()
  function visit(node,parent=__labels.root,x=0,y=0,row=0) {
    const local=id=>{
      if(typeof id!==__Type.String || !__validID.test(id))throw Error(__error.name+id)
      return parent+id
    }
    const X=n=>x+__number(n), Y=n=>y+__number(n)
    switch(node.kind) {
    case __Kind.Air:
      rows.push({kind:__Kind.Air,row,id:__labels.ambient,values:[X(node.x),Y(node.y)]})
      break
    case __Kind.Assembly: {
      const id=local(node.id), px=X(node.x??0), py=Y(node.y??0)
      if(paths.has(id)||id.length>__limits.pathLength||paths.size>=__limits.assemblies)throw Error(__error.path+id)
      paths.add(id)
      if(!parent){
        row=node.row
        groups.push({row,name:id,x:px,y:py})
      }
      if(node.travel) {
        const spec=__values(node.travel)
        if(spec.bond)spec.bond.to=local(spec.bond.to)
        if(spec.coil){
          const c=spec.coil
          c.fixedX=px+c.fixedX
          c.movingX=px+c.movingX
          c.y=py+c.y
        }
        cfg.slides.push({mass:0,...spec,id})
      }
      for(const child of node.items??[])visit(child,id+__labels.separator,px,py,row)
      break
    }
    case __Kind.Feature: {
      const id=local(node.id)
      if(node.shape===__Shape.Polygon){
        if(node.cut)throw Error(__error.polygon)
        rows.push({kind:__Shape.Polygon,row,id,values:node.points.flatMap(([a,b])=>[X(a),Y(b)])})
      } else {
        const disk=node.shape===__Shape.Circle
        const kind=disk?(node.cut?__Shape.Bore:__Shape.Disk):(node.cut?__Shape.Cut:__Shape.Box)
        const values=[X(node.x),Y(node.y),...(disk?[node.w/2]:[node.w,node.h])]
        rows.push({kind,row,id,values})
      }
      break
    }
    case __Kind.Turn:{
      const bridge=__values(node.bridge)
      if(bridge)bridge.x=X(bridge.x)
      cfg.turns.push({path:parent,axis:Y(node.axis),ports:(node.ports??[]).map(local),
        vertical:(node.vertical??[]).map(local),bridge})
      break
    }
    case __Kind.Fill: {
      const spec=__values(node.spec), helium=spec.helium??0
      cfg.fills.push({...spec,id:local(node.id),x:X(spec.x),y:Y(spec.y),helium,oxygen:__defaults.oxygenFraction*(1-helium)})
      break
    }
    case __Kind.Generator:
      if(cfg.generator)throw Error(__error.generator)
      cfg.generator={region:local(node.id),...__values(node.spec)}
      break
    case __Kind.Annulus:{
      if(cfg.annulus)throw Error(__error.annulus)
      const spec=__values(node.spec)
      cfg.annulus={...spec,x:X(spec.x),axis:Y(spec.axis)}
      break
    }
    default:throw Error(__error.domainNodes)
    }
  }
  for(const node of [...engine.nodes,...engine.extras])visit(node)
  const solver = engine.world.solver
  cfg.volume3D=solver===FlowSolver.Volume3D
  if(solver!==undefined && solver!==(cfg.annulus?FlowSolver.Local3D:cfg.volume3D?FlowSolver.Volume3D:FlowSolver.Planar))
    throw Error(__error.solver)
}
