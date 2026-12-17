const Materials = Object.freeze({
  Concrete: Object.freeze({name:"Concrete",density:2300}),
  Rubber: Object.freeze({name:"Rubber",density:1100}),
  Aluminium: Object.freeze({name:"Aluminium",density:2700}),
  Delrin: Object.freeze({name:"Delrin",density:1410}),
  Steel: Object.freeze({name:"Steel",density:7850}),
  Paper: Object.freeze({name:"Paper",density:800})
})
const cm=n=>Units.convert(n,"cm","mm"),inches=n=>Units.convert(n,"in","mm"),metres=n=>Units.convert(n,"m","mm")
const Pa=n=>Units.convert(n,"Pa","bar"),kPa=n=>Units.convert(n,"kPa","bar"),MPa=n=>Units.convert(n,"MPa","bar"),psi=n=>Units.convert(n,"psi","bar")
const grams=n=>Units.convert(n,"g","mg"),kg=n=>Units.convert(n,"kg","mg")
const milliseconds=n=>Units.convert(n,"ms","us"),seconds=n=>Units.convert(n,"s","us")
const newtons=x=>x
// Design records cross the isolated worker boundary as JSON.
const engineSettings = {}, rows = [], groups = []
function __finish(){return JSON.stringify({rows,groups,settings:engineSettings})}
const mm=x=>x, atm=x=>Units.convert(x,"atm","bar"), bar=x=>x, mg=x=>x, ratio=x=>x
const gramsPerSecond=x=>x, microseconds=x=>x, NPerM=x=>x, NsPerM=x=>x
const Units=(()=>{
  const table={
    mm:[1e-3,0,1,0],cm:[1e-2,0,1,0],m:[1,0,1,0],in:[.0254,0,1,0],
    Pa:[1,1,-1,-2],kPa:[1e3,1,-1,-2],MPa:[1e6,1,-1,-2],bar:[1e5,1,-1,-2],
    atm:[101325,1,-1,-2],psi:[6894.757293168,1,-1,-2],
    mg:[1e-6,1,0,0],g:[1e-3,1,0,0],kg:[1,1,0,0],
    us:[1e-6,0,0,1],ms:[1e-3,0,0,1],s:[1,0,0,1],
    N:[1,1,1,-2],"N/m":[1,1,0,-2],"Ns/m":[1,1,0,-1],"m/s":[1,0,1,-1],
    "kg/m3":[1,1,-3,0],"Pa.s":[1,1,-1,-1]
  }
  const policy = Object.freeze({maxVariables:32, dimensions:[1,2,3], zeroTolerance:1e-10})
  const message = Object.freeze({
    unknown:"Unknown unit ", incompatible:"Cannot convert ", to:" to ",
    variables:"Use up to 32 variables", positive:"Use positive finite magnitudes for π groups"
  })
  const lookup=u=>{if(!Array.isArray(table[u]))throw Error(message.unknown+u);return table[u]}
  function convert(n,from,to){
    const a=lookup(from),b=lookup(to)
    if(!Number.isFinite(n)||a.slice(1).some((v,i)=>v!==b[i+1]))throw Error(message.incompatible+from+message.to+to)
    return n*a[0]/b[0]
  }
  function pi(input){
    const names=Object.keys(input)
    if(names.length>policy.maxVariables)throw Error(message.variables)
    const columns=names.map(k=>lookup(input[k][1]))
    const mag=names.map((k,i)=>input[k][0]*columns[i][0])
    if(mag.some(n=>!(n>0&&Number.isFinite(n))))throw Error(message.positive)
    const rows=policy.dimensions.map(i=>columns.map(v=>v[i]))
    const pivots=[]
    for(let j=0;j<names.length&&pivots.length<rows.length;j++){
      const r=pivots.length
      const i=rows.findIndex((row,k)=>k>=r&&Math.abs(row[j])>policy.zeroTolerance)
      if(i<0)continue
      ;[rows[i],rows[r]]=[rows[r],rows[i]]
      rows[r]=rows[r].map(v=>v/rows[r][j])
      for(let k=0;k<rows.length;k++)if(k!==r)rows[k]=rows[k].map((v,l)=>v-rows[k][j]*rows[r][l])
      pivots.push(j)
    }
    const results=[]
    for(let j=0;j<names.length;j++)if(!pivots.includes(j)){
      const x=names.map(()=>0)
      x[j]=1
      pivots.forEach((k,i)=>x[k]=-rows[i][j])
      const powers={}
      names.forEach((k,i)=>{if(Math.abs(x[i])>policy.zeroTolerance)powers[k]=x[i]})
      results.push({powers,value:mag.reduce((v,n,i)=>v*Math.pow(n,x[i]),1)})
    }
    engineSettings.pi=results
    return results
  }
  return {convert,pi}
})()
