import { test } from "node:test"
import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { fileURLToPath } from "node:url"
import createWave from "../../examples/10-detonation-wave.ts"
import { session } from "../../sdk/viewer.ts"

const worker=fileURLToPath(new URL("../../sdk/viewer.ts",import.meta.url))
const wave=fileURLToPath(new URL("../../examples/10-detonation-wave.ts",import.meta.url))
const binary="--binary-volumes", line="\n", base64="base64"
const word=Uint32Array.BYTES_PER_ELEMENT, header=2*word
const cpu=1, maxBuffer=8*1024*1024
const requests=[{autoStudy:true,values:{backend:cpu}}, {advanceMs:1}, {advanceMs:1},
  {advanceMs:22}, {advanceMs:0}, {autoStudy:true,reset:true,values:{backend:cpu}}]
const input=requests.map(query=>JSON.stringify(query)).join(line)+line

test("desktop worker carries exact float fields once per step and keeps scene JSON compatible",async()=>{
  const output=execFileSync(process.execPath,[worker,wave,binary],{input,maxBuffer})
  const reference=session(createWave())
  let offset=0
  for (const request of requests) {
    const bytes=output.readUInt32LE(offset), floats=output.readUInt32LE(offset+word)
    offset+=header
    const packet=JSON.parse(output.toString("utf8",offset,offset+bytes))
    offset+=bytes
    const expected=await reference(request)
    if ("sample" in expected) {
      assert.equal(packet.sample.volumeData,undefined)
      assert.equal(packet.steps,expected.steps)
      assert.equal(packet.sample.ms,expected.sample.ms)
      const raw=expected.steps ? Buffer.from(expected.sample.volumeData!,base64) : Buffer.alloc(0)
      assert.deepEqual(output.subarray(offset,offset+floats),raw)
    } else {
      assert.equal(floats,0)
      assert.ok("motion" in expected && expected.motion && "volume" in expected.motion)
      assert.deepEqual(packet.motion.volume,expected.motion.volume)
      assert.equal(packet.motion.outputIntervalMs,22)
      assert.equal(packet.motion.samples[0].volumeData,expected.motion.samples[0].volumeData)
    }
    offset+=floats
  }
  assert.equal(offset,output.byteLength)
})
