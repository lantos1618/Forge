import { realpathSync } from "node:fs"
import { registerHooks } from "node:module"
import { dirname, isAbsolute, sep } from "node:path"
import { fileURLToPath, pathToFileURL } from "node:url"

const revisionKey="forge-preview", fileScheme="file:", dependencies=sep+"node_modules"+sep
const forgeSources=import.meta.dirname+sep
const sourceFile=/\.m?[jt]s$/, declaration=/\.d\.m?ts$/, typescript=/\.m?ts$/
const tsFormat="module-typescript", jsFormat="module"
const invalidSource="Preview requires a source file inside the running model’s folder."
const unusedSource="This file is not imported by the running model. The simulation is unchanged."
let revision=0

function localSource(path:string, root:string) {
  return path.startsWith(root) && !path.startsWith(forgeSources) && !path.includes(dependencies)
    && sourceFile.test(path) && !declaration.test(path)
}

// As with opening a model, only run trusted projects. Import the entry (never
// an arbitrary selected helper), with a private revision for its local graph.
// Normal imports, packages and the native Forge bindings keep their identity.
export async function importPreview(entry:string, edited:string, source:string) {
  if (!isAbsolute(entry) || !isAbsolute(edited) || typeof source!=="string") throw new Error(invalidSource)
  const model=realpathSync(entry), draft=realpathSync(edited), root=dirname(model)+sep
  if (!localSource(model,root) || !localSource(draft,root)) throw new Error(invalidSource)
  const id=String(++revision), graph=new Set<string>()
  function version(url:URL) {
    url.searchParams.set(revisionKey,id)
    graph.add(url.href)
    return url.href
  }
  let readDraft=false
  const hooks=registerHooks({
    resolve(specifier,context,next) {
      const resolved=next(specifier,context)
      if (!context.parentURL || !graph.has(context.parentURL) || !resolved.url.startsWith(fileScheme)) return resolved
      const url=new URL(resolved.url)
      return localSource(fileURLToPath(url),root) ? {...resolved,url:version(url)} : resolved
    },
    load(url,context,next) {
      if (!graph.has(url) || fileURLToPath(url)!==draft) return next(url,context)
      readDraft=true
      return {format:typescript.test(draft) ? tsFormat : jsFormat, source, shortCircuit:true}
    },
  })
  try {
    const module=await import(version(pathToFileURL(model)))
    if (!readDraft) throw new Error(unusedSource)
    return module
  } finally {
    hooks.deregister()
  }
}
