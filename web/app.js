import { viewport } from './renderer.js'

const $ = selector => document.querySelector(selector)
const el = (tag, text, className) => {
  const node = document.createElement(tag)
  if (text !== undefined) node.textContent = text
  if (className) node.className = className
  return node
}
const title = key => key.replace(/([a-z])([A-Z])/g,'$1 $2').replace(/^./,c=>c.toUpperCase())
const message = $('#message')
const model = $('#model')
const play = $('#play')
const speed = $('#speed')
let view, scene, sample, playing = false, ended = false, busy = false
let lastTick = 0, started = 0, simStart = 0
let metrics = []
const edits = new Map()
const queue = []
let pendingDrag

function notice(text, error=false) {
  message.textContent = text ?? ''
  message.hidden = !text
  message.classList.toggle('error',error)
}
message.onclick = () => { if (message.classList.contains('error')) notice() }

function run(value) {
  playing = value
  $('#triangle').toggleAttribute('hidden',value)
  $('#pause').toggleAttribute('hidden',!value)
  const label = value?'Pause':'Play'
  play.title = label+' (Space)'
  play.setAttribute('aria-label',label)
  $('#rate').textContent = value?'Running':ended?'Complete':'Paused'
  started = lastTick = performance.now()
  simStart = sample?.ms ?? 0
}

function setControls(controls) {
  const panel = $('#controls')
  const collapsed = new Set([...panel.querySelectorAll('details:not([open])')].map(d=>d.firstChild.textContent))
  panel.replaceChildren()
  const unused = new Map(controls.filter(c=>c.key!=='runMode' && !c.bake).map(c=>[c.key,c]))
  const selected = key => unused.get(key)?.value
  const backend = unused.get('manifoldBackend')?.options?.[selected('manifoldBackend')]
  const uniform = selected('airMesh')===0
  const coupled = selected('exhaust')===0
  const groups = [...(scene.playbackUI?.panels??[]), {title:'Model', inputs:[...unused.keys()]}]
  for (const group of groups) {
    const rows = el('details')
    rows.open = !collapsed.has(group.title)
    rows.append(el('summary', group.title))
    for (const key of group.inputs??[]) {
      const c = unused.get(key)
      if (!c) continue
      unused.delete(key)
      const row = el('div',undefined,'control')
      const label = el('label',undefined,'label')
      const unit = c.unit==='count'||c.unit==='choice'?'':' ('+c.unit+')'
      const name = ({
        throttlePct:'Throttle (%)',loadNm:'Load (N·m)',initialRpm:'Initial RPM',airPitch:'Cell size',
        metalGroups:'GPU groups',loadN:'Load (N)',loadMilliNm:'Load (mN·m)',heatJ:'Heat (J)',
        crankAngleDeg:'Crank angle (°)',advanceDeg:'Advance (°)',camDurationDeg:'Cam duration (°)',
      })[key] ?? title(key)+unit
      label.append(el('span',name))
      row.append(label)
      if (c.options) {
        const select = el('select')
        c.options.forEach((text,i)=>{
          const option = new Option(text,String(i))
          option.disabled = (text==='Metal' && !scene.builtWithMetal) ||
            (key==='airMesh' && backend==='WebGPU' && i>0) ||
            (key==='manifoldBackend' && text==='WebGPU' && !uniform)
          select.add(option)
        })
        if (backend) select.disabled = (key==='metalGroups' && (backend==='CPU' || (backend==='Auto' && !scene.builtWithMetal))) ||
          (!coupled && ['manifoldBackend','metalGroups','airMesh'].includes(key))
        if (key==='airMesh' && backend==='WebGPU') select.title = 'Select CPU or Auto to enable adaptive meshes'
        select.value = String(c.value)
        select.onchange = () => edit(c,Number(select.value))
        label.append(select)
      } else {
        const number = el('input')
        const range = el('input')
        number.type = 'number'
        range.type = 'range'
        const delta = c.max-c.min
        const step = c.unit==='count'?1:10**Math.floor(Math.log10(delta/100))
        for (const input of [number,range]) {
          Object.assign(input,{min:c.min,max:c.max,step,value:c.value})
          input.setAttribute('aria-label',name)
        }
        range.oninput = () => {
          number.value = range.value
          if (c.live) edit(c,Number(range.value))
        }
        range.onchange = () => { if (!c.live) edit(c,Number(range.value)) }
        number.onchange = () => {
          if (!number.checkValidity() || !number.value) { number.value = c.value; return }
          range.value = number.value
          edit(c,Number(number.value))
        }
        label.append(number)
        row.append(range)
      }
      rows.append(row)
    }
    if (rows.childElementCount>1) panel.append(rows)
  }
}

function edit(c, value) {
  edits.set(c.key,value)
}

function assembly(parts) {
  const tree = $('#tree')
  tree.replaceChildren()
  function level(container, items, depth) {
    const groups = new Map()
    for (const p of items) {
      const name = p.path[depth]
      if (!groups.has(name)) groups.set(name,[])
      groups.get(name).push(p)
    }
    for (const [name, group] of groups) {
      const keys = group.map(p=>p.path.join('/'))
      const input = el('input')
      input.type = 'checkbox'
      const label = el('label')
      label.append(input,el('span',name))
      input.onchange = () => {
        view.show(keys,input.checked)
        refresh()
      }
      checks.push(() => {
        const visible = keys.filter(view.visible).length
        input.checked = visible===keys.length
        input.indeterminate = visible>0 && visible<keys.length
      })
      if (group.length===1 && group[0].path.length===depth+1) container.append(label)
      else {
        const details = el('details'), heading = el('summary'), children = el('div')
        heading.append(label)
        details.append(heading,children)
        container.append(details)
        level(children,group.filter(p=>p.path.length>depth+1),depth+1)
      }
    }
  }
  const checks = []
  const refresh = () => checks.forEach(fn=>fn())
  level(tree,parts,0)
  refresh()
}

const fallbackMetrics = [
  ['rpm','Shaft','rpm',0],['pressureBar','Pressure','bar abs',2],['temperatureK','Gas','K',0],
  ['loadN','Load','N',1],['peakStress','Peak stress','MPa',2,1e-6],['peakPressure','Peak pressure','',2],
  ['mm','Travel','mm',2],['force','Spring','N',2],['contacts','Contacts','',0],
].map(([field,label,unit,digits,scale])=>({field,label,unit,digits,scale}))

function telemetry(first) {
  const declared = (scene.playbackUI?.panels??[]).flatMap(p=>p.readouts??[])
  const fields = declared.length?declared:fallbackMetrics
  const root = $('#metrics')
  root.replaceChildren()
  metrics = fields.filter(m=>Number.isFinite(first[m.field])).slice(0,4).map(m => {
    const line = el('div',undefined,'values'), out = el('output')
    line.append(el('span',m.label),out)
    root.append(line)
    return {...m,out}
  })
}

function display(next, timing) {
  sample = next
  view.frame(sample)
  $('#analysis').textContent = sample.analysis ?? model.selectedOptions[0].text.split(' · ')[1]
  $('#resolution').textContent = sample.resolution ?? ''
  for (const m of metrics)
    m.out.textContent = (sample[m.field]*(m.scale??1)).toFixed(m.digits)+' '+(m.unit??'')
  $('#clock').textContent = sample.ms>=1000?(sample.ms/1000).toFixed(3)+' s':Number(sample.ms.toFixed(3))+' ms'
  $('#supply').textContent = sample.supplying?'Vent':'Supply'
  if (playing && performance.now()-started>350) {
    const now = performance.now(), rate = (sample.ms-simStart)/(now-started)
    $('#rate').textContent = 'Actual '+Number(rate.toPrecision(3))+'×'
    simStart = sample.ms
    started = now
  }
  if (timing) $('#timing').textContent = 'Solver '+timing.solveMs.toFixed(2)+' ms  ·  Advanced '+Number(timing.advancedMs.toPrecision(3))+' ms'
}

function install(data, fresh) {
  const oldSpeed = speed.value
  scene = data
  ended = false
  const motion = scene.motion
  const first = motion.samples[0]
  view.setScene(scene.parts,motion,fresh)
  if (fresh) view.view('iso')
  setControls(scene.controls)
  assembly(scene.parts)
  $('#summary').textContent = scene.parts.length+' parts  ·  '+(scene.grams/1000).toLocaleString(undefined,{maximumFractionDigits:3})+' kg'
  $('#hint').textContent = motion.fixed?'Drag a moving part · Drag empty space to orbit · Shift drag to pan':'Drag to orbit · Shift drag to pan · Scroll to zoom'
  $('#status').hidden = false
  $('#timing').textContent = ''
  $('#playback').hidden = motion.kind!=='dynamic'
  $('#supply').hidden = !motion.supply
  $('#mode').textContent = motion.kind==='equilibrium'?'Static':'Live'
  $('[data-toggle="field"]').hidden = !(first.gas || first.volumeData)
  const target = motion.playbackScale ?? 1
  const rates = new Set([1,0.5,0.1,0.05,0.01,0.001,0.0001,target])
  speed.replaceChildren(...[...rates].sort((a,b)=>b-a).map(r=>new Option('Target '+r+'×',String(r))))
  speed.value = fresh || !rates.has(Number(oldSpeed))?String(target):oldSpeed
  telemetry(first)
  display(first)
  run(playing && !fresh)
  notice(data.notice,!!data.notice)
}

function step() {
  const motion = scene.motion
  const now = performance.now()
  const dt = Math.max(1,Math.min(50,now-lastTick))*Number(speed.value)
  lastTick = now
  return {action:'step',ms:Math.min(50,motion.outputIntervalMs??50,motion.initialBatchMs??50,dt)}
}

// A session has one writer. Coalesce slider and drag events while the
// previous solve is in flight. Never enqueue wall-time catch-up work.
async function send(body) {
  busy = true
  const loading = body.action==='open'||body.action==='reset'
  if (loading) {
    run(false)
    notice(body.action==='open'?'Loading '+model.selectedOptions[0].text+'…':'Resetting…')
    model.disabled = true
    $('#controls').inert = true
  }
  try {
    const response = await fetch('/api',{method:'POST',headers:{'Content-Type':'application/json'},
      body:JSON.stringify({id:scene?.id,...body})})
    const data = await response.json()
    if (!response.ok) throw Error(data.error)
    if (data.parts) {
      install(data,body.action==='open')
      if (body.replay) run(true)
    }
    else if (data.liveEdit) {
      scene.controls = data.controls
      if (data.geometry) {
        view.setScene(data.geometry.parts,scene.motion,false)
        view.frame(sample)
        $('#summary').textContent = data.geometry.parts.length+' parts  ·  '+(data.geometry.grams/1000).toFixed(3)+' kg'
      }
    } else if (data.sample) {
      display(data.sample,body.action==='step'?data:null)
      if (data.done) {ended=true;run(false)}
    }
  } catch (error) {
    run(false)
    queue.length = 0
    edits.clear()
    pendingDrag = undefined
    if (scene) {
      model.value = scene.name
      setControls(scene.controls)
    }
    notice(error.message+'\nClick to dismiss',true)
  } finally {
    if (loading) {
      model.disabled = false
      $('#controls').inert = false
    }
    busy = false
  }
}

function tick() {
  requestAnimationFrame(tick)
  if (busy) return
  if (queue.length) return void send(queue.shift())
  if (edits.size) {
    const values = Object.fromEntries(edits)
    edits.clear()
    return void send({action:'edit',values})
  }
  if (pendingDrag) {
    const drag = pendingDrag
    pendingDrag = undefined
    return void send(drag)
  }
  if (playing) void send(step())
}

function sidebar(open) {
  $('aside').hidden = !open
  $('#collapse').setAttribute('aria-expanded',String(open))
}
sidebar(innerWidth>820)
$('#collapse').onclick = () => sidebar($('aside').hidden)
for (const tab of ['parameters','assembly']) $('#'+tab).onclick = () => {
  $('#parameters').setAttribute('aria-pressed',String(tab==='parameters'))
  $('#assembly').setAttribute('aria-pressed',String(tab==='assembly'))
  $('#controls').hidden = tab!=='parameters'
  $('#tree').hidden = tab!=='assembly'
}
function load() {
  run(false)
  queue.length = 0
  pendingDrag = undefined
  edits.clear()
  queue.push({action:'open',name:model.value})
}
model.onchange = load
$('#reset').onclick = () => {run(false);queue.push({action:'reset'})}
play.onclick = () => {
  if (ended) queue.push({action:'reset',replay:true})
  else run(!playing)
}
$('#step').onclick = () => {run(false);if (!ended) queue.push(step())}
$('#supply').onclick = () => {queue.push({action:'supply',on:!sample.supplying});run(true)}
$('#fit').onclick = () => view?.fit()
for (const b of document.querySelectorAll('[data-view]')) b.onclick = () => view?.view(b.dataset.view)
for (const b of document.querySelectorAll('[data-toggle]')) b.onclick = () => {
  const active = b.getAttribute('aria-pressed')!=='true'
  b.setAttribute('aria-pressed',String(active))
  view?.toggle(b.dataset.toggle,active)
}
document.onkeydown = e => {
  if (e.target.matches('input,select,button,summary') || e.repeat || e.metaKey || e.ctrlKey) return
  if (e.code==='Space' && !$('#playback').hidden) { e.preventDefault(); play.click() }
  if (e.code==='KeyF') view?.fit()
}

try {
  view = await viewport($('canvas'),text=>{run(false);notice(text,true)})
  $('#gpu').classList.add('ready')
  view.grip = (point,name) => {
    if (name) {
      queue.push({action:'grip',name,point})
      run(true)
    } else pendingDrag = {action:'grip',point}
  }
  load()
  tick()
} catch (error) {
  notice(error.message,true)
}
