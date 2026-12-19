import type { MeshPart } from "./Engine.ts"

const INVALID_METADATA = "A tool needs a unique ID, label, valid scope and optional file extension"
const INVALID_RESULT = "A tool must return text or file bytes"
const SELECT_PART = "Select a part to run this tool"
const UNKNOWN_TOOL = "Unknown tool"
const TOOL_ID = /^[a-z0-9][a-z0-9._-]*$/i
const FILE_EXTENSION = /^[a-z0-9]+$/i
const PART = "part"
const ASSEMBLY = "assembly"
const BASE64 = "base64"
type Output = Uint8Array | string
interface Metadata {
  readonly id: string
  readonly label: string
  readonly extension?: string
}
interface Context {
  readonly parts: readonly MeshPart[]
  readonly settings: Readonly<Record<string, number>>
}
type Action<C> = (context: C) => Output | Promise<Output>

export type Plugin = Metadata & (
  | { readonly scope: typeof PART; readonly run: Action<Context & { readonly part: MeshPart }> }
  | { readonly scope: typeof ASSEMBLY; readonly run: Action<Context> }
)

/** Register code explicitly in the trusted model module. No folder scanning. */
export function definePlugin(plugin: Plugin): Plugin {
  return Object.freeze({ ...plugin })
}

export function registry(plugins: readonly Plugin[]) {
  const tools = new Map<string, Plugin>()
  for (const plugin of plugins) {
    const { id, scope, label, extension, run } = plugin
    if (!id || !TOOL_ID.test(id) || tools.has(id) || !label?.trim() ||
        (scope !== PART && scope !== ASSEMBLY) || typeof run !== "function" ||
        (extension !== undefined && !FILE_EXTENSION.test(extension))) throw new TypeError(INVALID_METADATA)
    tools.set(id, plugin)
  }
  const describe = plugins.map(({ id, label, scope, extension }) => ({ id, label, scope, extension }))
  async function execute(id: string, context: Context, index?: number) {
    const tool = tools.get(id)
    if (!tool) throw new Error(UNKNOWN_TOOL)
    const part = index === undefined ? undefined : context.parts[index]
    if (tool.scope === PART && (!Number.isSafeInteger(index) || !part)) throw new Error(SELECT_PART)
    const value = await (tool.scope === PART ? tool.run({ ...context, part: part! }) : tool.run(context))
    if (tool.extension) {
      if (typeof value === "string" || value instanceof Uint8Array)
        return { data: Buffer.from(value).toString(BASE64) }
    } else if (typeof value === "string") return { message: value }
    throw new TypeError(INVALID_RESULT)
  }
  return { describe, execute }
}
