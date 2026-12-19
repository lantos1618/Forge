import assert from "node:assert/strict"
import { mkdir, mkdtemp, readFile, realpath, rm, symlink, writeFile } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { test, type TestContext } from "node:test"
import { pathToFileURL } from "node:url"
import { importPreview } from "../../sdk/SourcePreview.ts"
import { u } from "../../sdk/Units.ts"

const units=new URL("../../sdk/Units.ts",import.meta.url)
const entryCode=`import { bore } from "./model.mjs"
export const entry=import.meta.filename, main=import.meta.main
export { u } from "${units.href}"
export default () => bore`
const helperCode="export const bore:number=30", previewCode="export const bore:number=34"
const invalidCode="export const bore:number="
const initial=30, changed=34

async function project(t:TestContext) {
  const dir=await mkdtemp(join(tmpdir(),"forge draft #"))
  t.after(()=>rm(dir,{recursive:true,force:true}))
  const root=join(dir,"model"), entry=join(root,"entry.ts"), helper=join(root,"parts","bore.ts")
  await mkdir(join(root,"parts"),{recursive:true})
  await writeFile(entry,entryCode)
  await writeFile(join(root,"model.mjs"),'export { bore } from "./parts/bore.ts"')
  await writeFile(helper,helperCode)
  return {dir,root,entry,helper}
}

test("preview evaluates TS at the original path and keeps shared imports intact",async t=>{
  const {entry}=await project(t)
  const original=await import(pathToFileURL(entry).href)
  const draft=await importPreview(entry,entry,entryCode+" + 1")
  assert.equal(draft.default(),initial+1)
  assert.equal(draft.entry,await realpath(entry))
  assert.equal(draft.main,false)
  assert.equal(draft.u,u)
  assert.equal(original.default(),initial)
  assert.equal(await readFile(entry,"utf8"),entryCode)
})

test("nested helper edits recover after syntax errors without replacing imports or files",async t=>{
  const {entry,helper}=await project(t)
  await assert.rejects(importPreview(entry,helper,invalidCode),SyntaxError)
  const [first,second]=await Promise.all([previewCode,helperCode].map(code=>importPreview(entry,helper,code)))
  assert.equal(first.default(),changed)
  assert.equal(second.default(),initial)
  assert.equal((await import(pathToFileURL(entry).href)).default(),initial)
  assert.equal(await readFile(helper,"utf8"),helperCode)
})

test("preview never evaluates a selected unrelated file and rejects paths outside the source tree",async t=>{
  const {dir,root,entry}=await project(t)
  const unused=join(root,"unused.ts"), outside=join(dir,"other.ts"), link=join(root,"link.ts")
  const types=join(root,"model.d.ts")
  for (const file of [unused,outside,types]) await writeFile(file,invalidCode)
  await symlink(outside,link)
  await assert.rejects(importPreview(entry,unused,invalidCode),/not imported/)
  for (const file of [outside,link,types]) await assert.rejects(importPreview(entry,file,invalidCode),/inside/)
})
