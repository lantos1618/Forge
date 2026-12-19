import { strToU8, zipSync } from "fflate"
import type { MeshPart } from "../sdk/Engine.ts"
import { indexedMesh } from "./Mesh.ts"

// 3MF Core, OPC package relationships and content types.
const DECLARATION = '<?xml version="1.0" encoding="UTF-8"?>'
const MODEL = "3D/3dmodel.model"
const TYPES = "[Content_Types].xml"
const RELS = "_rels/.rels"
const CORE = "http://schemas.microsoft.com/3dmanufacturing/core/2015/02"
const START = "http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"
const PACKAGE = "http://schemas.openxmlformats.org/package/2006"
const CONTENT_TYPES = `${DECLARATION}<Types xmlns="${PACKAGE}/content-types">
<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
<Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>
</Types>`
const RELATIONSHIPS = `${DECLARATION}<Relationships xmlns="${PACKAGE}/relationships">
<Relationship Target="/${MODEL}" Id="model" Type="${START}"/>
</Relationships>`
const BAD_SCENE = "Select at least one solid for 3MF export"
const PATH = " / "
const FIRST_OBJECT = 1
const ZIP_LEVEL = 6
const INVALID_XML = /[^\u0009\u000A\u000D\u0020-\uD7FF\uE000-\uFFFD\u{10000}-\u{10FFFF}]/gu

function escapeName(name: string) {
  return name.replace(INVALID_XML, "�").replaceAll("&", "&amp;").replaceAll('"', "&quot;")
    .replaceAll("<", "&lt;").replaceAll(">", "&gt;")
}

/** One independently selectable object per solid, in the resolved design pose. */
export function threeMF(parts: readonly MeshPart[]): Uint8Array {
  if (!parts.length) throw new Error(BAD_SCENE)
  const objects: string[] = [], items: string[] = []
  for (const [index, part] of parts.entries()) {
    const id = FIRST_OBJECT + index
    const { vertices, faces } = indexedMesh(part)
    const name = escapeName(part.path.join(PATH))
    objects.push(`<object id="${id}" name="${name}" type="model"><mesh><vertices>`)
    for (const [x,y,z] of vertices) objects.push(`<vertex x="${x}" y="${y}" z="${z}"/>`)
    objects.push("</vertices><triangles>")
    for (const [a,b,c] of faces) objects.push(`<triangle v1="${a}" v2="${b}" v3="${c}"/>`)
    objects.push("</triangles></mesh></object>")
    items.push(`<item objectid="${id}"/>`)
  }
  const model = `${DECLARATION}<model xmlns="${CORE}" unit="millimeter" xml:lang="en-US">
<resources>${objects.join("")}</resources><build>${items.join("")}</build></model>`
  return zipSync({
    [TYPES]: strToU8(CONTENT_TYPES), [RELS]: strToU8(RELATIONSHIPS), [MODEL]: strToU8(model),
  }, { level: ZIP_LEVEL })
}
