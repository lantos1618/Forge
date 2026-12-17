"""Compare a candidate backend's JSON with the archived numerical baseline."""
import json
import math
import sys
from pathlib import Path

# A small absolute floor handles noise near zero. Else allow 0.05% of the value.
ABS = {
    "step":0,"datum":1e-6,"temperature_K":1e-5,"liquid_pct":1e-5,"input_J":1e-6,
    "stress_MPa":1e-6, "strain_pct":1e-6,"plastic_pct":1e-6,"damage_pct":1e-6,
    "reactant_mass_fraction":1e-6,"product_mass_fraction":1e-6,
    "time_s": 1e-13, "pressure_Pa": 2.0, "mass_kg": 1e-11,
    "inventory_kg": 1e-11, "oxygen_kg": 1e-11, "tagged_kg": 1e-11,
    "flow_kg_s": 2e-6, "energy_J": 1e-5, "peak_mach": 2e-4,
    "seal_travel_m": 1e-8, "seal_bow_m": 1e-8, "seal_load_N": 1e-4,
    "travel": 1e-4, "aperture": 1e-4, "angle_deg": 0.02,
}


def compare(expected, found, path=()):
    label = " / ".join(path)
    if isinstance(expected, dict):
        if not isinstance(found, dict) or set(expected) != set(found):
            raise ValueError(f"{label} has missing or unexpected fields")
        for key in expected:
            compare(expected[key], found[key], (*path, key))
    elif isinstance(expected, list):
        if not isinstance(found, list) or len(expected) != len(found):
            raise ValueError(f"{label} has the wrong length")
        for i, (a, b) in enumerate(zip(expected, found)):
            compare(a, b, (*path, str(i)))
    elif isinstance(expected, (int, float)) and not isinstance(expected, bool):
        if type(found) not in (int, float) or not math.isfinite(found):
            raise ValueError(f"{label} must be a finite number")
        if len(path) >= 2 and path[-2] == "values":
            name = path[-1].split("/")[0]
            tol = ABS[name]
            relative = 0 if name in ("time_s","step") else 5e-4
        else:
            tol, relative = (0, 0) if isinstance(expected, int) else (1e-14, 1e-12)
        if not math.isclose(expected, found, abs_tol=tol, rel_tol=relative):
            raise ValueError(f"{label} expected {expected}, got {found}")
    elif type(found) != type(expected) or expected != found:
        raise ValueError(f"{label} expected {expected!r}, got {found!r}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage  python3 reference/measurements/compare.py candidate.json")
    try:
        source = Path(__file__).with_name("reference.json")
        reference = json.loads(source.read_text())
        candidate = json.loads(Path(sys.argv[1]).read_text())
        compare(reference, candidate)
        n = sum(len(v["run"]["samples"]) for v in reference["cases"].values())
        print(f"PASS · {len(reference['cases'])} scenes, {n} snapshots, all observables within tolerance")
    except (ValueError, OSError, OverflowError) as error:
        sys.exit(f"FAIL · {error}")
