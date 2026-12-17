"""Check the design construction boundary and the host/shader interface."""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
BOUNDARIES = {
    "Examples/QEV.ts": "// Construction",
    "Examples/Car.ts": "const tread =",
    "TypeScript/physical.js": "function __number(",
    "TypeScript/compiler.js": "function createCompiler(",
    "TypeScript/runtime.js": "const lookup=",
    "Source/Engine.swift": "func gasR(",
    "Source/Docking.swift": "extension Workspace",
    "Source/Annulus.swift": "struct Annulus:",
    "Source/DispatchProfile.swift": "static func identical(",
    "Source/CavityPorts.swift": "let records:",
    "Source/TurnReadout.swift": "struct FrameRates",
    "Source/VelocityScale.swift": "struct VelocityScale",
    "Source/FlowPlane.swift": "struct FlowPlane",
    "Source/GasPartition.swift": "let indices:",
    "Source/FieldRaster.swift": "private static func spans(",
    "Source/SolverReport.swift": "static func summary(",
}
# The two designs use zero, one and two for origins, indexing and radii.
DIMENSION = re.compile(r"(?<![\w.])(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?(?!\w)")
STRUCTURAL = {"0", "1", "2"}
SLOTS = re.compile(r"\b([a-zA-Z]+)\s*=\s*(\d+)")
errors = []

for path, start in BOUNDARIES.items():
    text = (ROOT / path).read_text()
    head, found, body = text.partition(start)
    if not found:
        errors.append(f"{path} missing construction boundary {start!r}")
        continue
    for line, raw in enumerate((start + body).splitlines(), head.count("\n") + 1):
        code = raw.partition("//")[0]
        marks = '"' if path.endswith(".swift") else "\"'"+chr(96)
        if any(mark in code for mark in marks):
            errors.append(f"{path}:{line} move text into the declaration block")
        if path.endswith(".ts"):
            for value in DIMENSION.findall(code):
                if value not in STRUCTURAL:
                    errors.append(f"{path}:{line} name the design value {value}")

def slots(path, marker, prefix):
    text = (ROOT / path).read_text().split(marker, 1)[1].split("}", 1)[0]
    return {k[len(prefix):].lower(): int(v) for k, v in SLOTS.findall(text) if k.startswith(prefix)}

host = slots("Source/Engine.swift", "enum GasSlot {", "")
gpu = slots("Source/Flow.metal", "enum GasSlot : uint {", "Gas")
if not host or host != gpu or len(set(host.values())) != len(host):
    errors.append(f"Gas buffer slots disagree or overlap. Swift {host}, Metal {gpu}")
def constant(path, name):
    return int(re.search(rf"\b{name}\s*=\s*([0-9_]+)", (ROOT / path).read_text()).group(1))

index_bits = constant("Source/GasPartition.swift", "distanceShift")
if index_bits != constant("Source/Flow.metal", "cellIndexBits") or constant("Source/Engine.swift", "capacity") > 1 << index_bits:
    errors.append("Packed cell indices must fit the mesh and agree across Swift and Metal")
if errors:
    sys.exit("\n".join(errors))
print(f"PASS · {len(BOUNDARIES)} declaration boundaries and {len(host)} shared gas buffer slots")
