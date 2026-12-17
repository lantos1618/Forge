type Quantity<U extends string> = number & { readonly __unit: U }
type Length = Quantity<"mm">
type Pressure = Quantity<"bar">
type Mass = Quantity<"mg">
type MassFlow = Quantity<"g/s">
declare function gramsPerSecond(value:number):MassFlow
type Duration = Quantity<"µs">
type Stiffness = Quantity<"N/m">
type Damping = Quantity<"Ns/m">
declare function bar(n: number): Pressure
declare function mg(n: number): Mass
declare function microseconds(n: number): Duration
declare function NPerM(n: number): Stiffness
declare function NsPerM(n: number): Damping
declare function cm(n:number):Length
declare function inches(n:number):Length
declare function metres(n:number):Length
declare function Pa(n:number):Pressure
declare function kPa(n:number):Pressure
declare function MPa(n:number):Pressure
declare function psi(n:number):Pressure
declare function grams(n:number):Mass
declare function kg(n:number):Mass
declare function milliseconds(n:number):Duration
declare function seconds(n:number):Duration
type UnitName = "mm"|"cm"|"m"|"in"|"Pa"|"kPa"|"MPa"|"bar"|"atm"|"psi"|"mg"|"g"|"kg"|"us"|"ms"|"s"|"N"|"N/m"|"Ns/m"|"m/s"|"kg/m3"|"Pa.s"
declare const Units:{
  convert(n:number,from:UnitName,to:UnitName):number
  pi(input:Record<string,[number,UnitName]>):Array<{powers:Record<string,number>,value:number}>
}
type Force = Quantity<"N">
type Ratio = Quantity<"1">
declare function ratio(n:number):Ratio
declare function mm(n:number):Length
declare function atm(n:number):Pressure
declare function newtons(n:number):Force
type Matter = {name:string,density:number}
declare const Materials: Readonly<Record<"Aluminium"|"Steel"|"Paper"|"Delrin"|"Concrete"|"Rubber",Readonly<Matter>>>
// Signal inputs are deliberately distinct from read-only solver outputs.
type Power = Quantity<"W">
type Acceleration = Quantity<"m/s²">
declare function watts(n:number):Power
declare function mps2(n:number):Acceleration
declare function m(n:number):Length
type Input<T> = T | Signal<T>
interface Signal<T> {
  readonly value:T
  mul(factor:number):Signal<T>
  div(factor:number):Signal<T>
  add(value:Input<T>):Signal<T>
  sub(value:Input<T>):Signal<T>
}
interface Slider<T> extends Signal<T> {
  label(title:string):this
  range(low:T, high:T):this
  step(interval:T):this
}
declare function slider<T extends Length|Power|Mass|Pressure|Duration|Force|Stiffness|MassFlow|Ratio>(value:T):Slider<T>
interface ContactMaterial extends Matter {
  friction(value:number|{static:number,dynamic:number}):ContactMaterial
  restitution(value:number):ContactMaterial
}
declare function material(base:Matter):ContactMaterial
declare const Joint:{readonly Axle:"axle"}
declare const Axis:{readonly Y:"y", readonly Z:"z"}
declare const Backend:{readonly Metal:"metal"}
declare const View: {readonly Model:"3d", readonly Section:"section"}
declare const Plane: {readonly XY:"XY"}
declare const FlowSolver: {readonly Planar:"planar", readonly Local3D:"planar+annular3d", readonly Volume3D:"3d"}
declare const Resolver:{readonly Mechanics:"mechanics",readonly Contact:"contact",readonly Thermal:"thermal",readonly PhaseChange:"phase"}
interface Observation<T> { readonly __reading:T }
interface DisplayReading<T> {
  label(name:string):this
  unit(value:T extends Mass ? "kg"|"g"|"mg" : T extends Length ? "mm"|"m" : never):this
}
interface GraphReading<T> extends DisplayReading<T> { history(window:Duration):this }
declare function gauge<T>(output:Observation<T>):DisplayReading<T>
declare function graph<T>(output:Observation<T>):GraphReading<T>
interface Profile<M extends boolean = false> {
  readonly __profile:M
  at(x:Dim, y:Dim):PositionedProfile
  material(value:Matter):Profile<true>
  subtract(cutter:Profile<boolean>):Profile<M>
  extrude(depth:Input<Length>):Solid<M>
  revolve(axis:"y",innerRadius?:Input<Length>):Solid<M>
}
interface Solid<M extends boolean = false> {
  readonly __solid:M
  material(value:Matter):Solid<true>
  subtract(cutter:Solid<boolean>):Solid<M>
  name(value:string):Solid<M>
  fixed():Solid<M>
  draggable():Solid<M>
  position(x:Input<Length>,y:Input<Length>):Solid<M>
  joint(type:"axle", child:Solid<true>, options:{anchor:[Input<Length>,Input<Length>],axis?:"z"}):Solid<M>
  readonly mass:Observation<Mass>
  readonly volume:Observation<Quantity<"mm³">>
  readonly inertia:Observation<Quantity<"kg·m²">>
  readonly temperature:Observation<Quantity<"K">>
  readonly liquidFraction:Observation<Quantity<"%">>
  readonly height:Observation<Length>
}
declare function square(size:Input<Length>):Profile
declare function square(mat:Matter,size:Input<Length>):Profile<true>
declare function rectangle(w:Input<Length>,h:Input<Length>):Profile
declare function rectangle(mat:Matter,w:Input<Length>,h:Input<Length>):Profile<true>
declare function circle(radius:Input<Length>):Profile
declare function circle(mat:Matter,radius:Input<Length>):Profile<true>
declare function physical(spec:{geometry:Solid<boolean>,material:Matter}):Solid<true>
declare function physical():{geometry(value:Solid<boolean>):Solid<boolean>}
interface Environment {readonly __room:unique symbol}
interface Heater {readonly __heat:unique symbol}
declare function heatSource(power:Input<Power>):{attach(body:Solid<true>):Heater}
declare function atmosphere(options?:{pressure?:Pressure,temperature?:number}):Environment
interface PhysicalEngine {
  register(...controls:(Slider<any>|DisplayReading<any>|ButtonControl)[]):this
  scene(nodes:readonly (Solid<true>|Heater|Environment)[]):this
  scene(nodes:readonly SectionNode[]):this
  add(...nodes:SectionNode[]):this
  view(options:{mode:"3d"|"section",plane:"XY",z:Length}):this
  domain(spec:{width:Length,height:Length,depth:Length,resolution:Length,sponge:Length,freeAirLOD?:1|2|4,solver?:"planar"|"planar+annular3d"|"3d",stepsPerTick?:number|'auto'}):this
  measure(signals:Record<string,Probe>):this
  gravity(acceleration:Acceleration):this
  backend(value:"metal"):this
  resolvers(...modes:("mechanics"|"contact"|"thermal"|"phase")[]):this
  play():this
  pause():this
}
declare function createEngine():PhysicalEngine

type Dim = Input<Length>
interface Feature { readonly __feature:unique symbol }
interface PositionedProfile { name(id:string):Feature }
declare function polygon(points:readonly [Dim,Dim][]):PositionedProfile
interface RubberLaw {name:string,density:number,shear:Input<Pressure>,damping:Damping}
interface ReturnSpring {fixedX:Dim,movingX:Dim,y:Dim,radius:Dim,freeLength:Dim,rate:Input<Stiffness>}
interface Travel {
  stroke:Dim
  backTravel?:Dim
  mass?:Input<Mass>
  material?:RubberLaw
  damping?:Damping
  motorForce?:Input<Force>
  color?:string
  coil?:ReturnSpring
  bond?:{to:string,material:RubberLaw,width:Dim,thickness:Dim,bendDegrees?:number}
}
interface SectionNode { readonly __section:unique symbol }
interface Assembly extends SectionNode {
  at(x:Dim,y:Dim):Assembly
  add(...items:(Feature|Assembly)[]):Assembly
  subtract(...items:Feature[]):Assembly
  revolve(axis:Dim,options?:{ports?:string[],vertical?:string[],bridge?:{x:Dim,width:Dim,inner:Dim,outer:Dim}}):Assembly
  fill(name:string,spec:{x:Dim,y:Dim,width:Dim,height:Dim,pressure:Input<Pressure>,helium?:Input<Ratio>,capacityMM3?:number}):Assembly
  generator(region:string,spec:{active:boolean,target:Input<Pressure>,rate:Input<MassFlow>}):Assembly
  annulus(spec:{x:Dim,axis:Dim,length:Dim,inner:Dim,outer:Dim}):Assembly
}
declare function assembly(name:string):Assembly
declare function slide(name:string,spec:Travel):Assembly
declare function freeAir(x:Dim,y:Dim):SectionNode
interface ButtonControl { readonly __button:unique symbol }
declare function button(label:string,key:string,target:number):ButtonControl
interface Probe {readonly __probe:unique symbol}
declare function flux(line:{x:Dim,y:Dim,height:Dim}):Probe
declare function lipOpening(region:string):Probe
declare function lipFlow(region:string):Probe
declare function shearOffset(region:string):Probe
declare function annulusPressure(region:"upper"|"middle"|"lower"):Probe
declare function annulusFlow():Probe
declare function refillRate():Probe
