import type { MeshPart } from "../src/index.ts"
import { faceNormal, indexedMesh, type Triple } from "./Mesh.ts"

const HEADER = new TextEncoder().encode("Forge | millimetres")
const HEADER_BYTES = 80
const COUNT_BYTES = Uint32Array.BYTES_PER_ELEMENT
const FLOAT_BYTES = Float32Array.BYTES_PER_ELEMENT
const ATTRIBUTE_BYTES = Uint16Array.BYTES_PER_ELEMENT
const FACET_BYTES = 12 * FLOAT_BYTES + ATTRIBUTE_BYTES
const LITTLE_ENDIAN = true

/** Binary STL of one resolved solid in millimetres. Normals are computed
 * from the same rounded vertices that a slicer will read. */
export function stl(part: MeshPart): Uint8Array {
  const { vertices, faces } = indexedMesh(part)
  const result = new Uint8Array(HEADER_BYTES + COUNT_BYTES + faces.length * FACET_BYTES)
  const data = new DataView(result.buffer)
  result.set(HEADER)
  data.setUint32(HEADER_BYTES, faces.length, LITTLE_ENDIAN)
  let offset = HEADER_BYTES + COUNT_BYTES
  function write(point: Triple) {
    for (const value of point) {
      data.setFloat32(offset, value, LITTLE_ENDIAN)
      offset += FLOAT_BYTES
    }
  }
  for (const [i,j,k] of faces) {
    const a = vertices[i], b = vertices[j], c = vertices[k]
    const [x,y,z] = faceNormal(a,b,c)
    const length = Math.hypot(x,y,z)
    write([x/length, y/length, z/length])
    write(a)
    write(b)
    write(c)
    offset += ATTRIBUTE_BYTES // zero-filled, no vendor colour extension
  }
  return result
}
