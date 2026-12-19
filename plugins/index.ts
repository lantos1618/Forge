import { definePlugin } from "../sdk/Plugins.ts"
import { stl } from "./Stl.ts"
import { dxf, svg } from "./Profiles.ts"
import { threeMF } from "./ThreeMF.ts"

export { stl, dxf, svg, threeMF }
const PACKAGE = { id: "3mf", label: "3MF · All parts", extension: "3mf" }
const SINGLE = { id: "part.3mf", label: "3MF · Selected part", extension: "3mf" }
const STL = { id: "stl", label: "STL · Selected part", extension: "stl" }
const DXF = { id: "dxf", label: "DXF · XY section", extension: "dxf" }
const SVG = { id: "svg", label: "SVG · XY section", extension: "svg" }
const PART = "part", ASSEMBLY = "assembly"

export const builtins = [
  definePlugin({ ...PACKAGE, scope: ASSEMBLY, run: ({ parts }) => threeMF(parts) }),
  definePlugin({ ...SINGLE, scope: PART, run: ({ part }) => threeMF([part]) }),
  definePlugin({ ...STL, scope: PART, run: ({ part }) => stl(part) }),
  definePlugin({ ...DXF, scope: PART, run: ({ part }) => dxf(part) }),
  definePlugin({ ...SVG, scope: PART, run: ({ part }) => svg(part) }),
]
