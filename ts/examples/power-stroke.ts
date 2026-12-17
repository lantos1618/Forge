import { b, u } from "../src/index.ts"
import { pistonStudy } from "./pneumatic.ts"

// One idealized power stroke. A prescribed heat pulse enters a sealed
// charge initially at ambient pressure. There is no reaction or flame model.
const energy = [0, 1, 2, 4, 6] as const
const duration = [10, 20, 40] as const
const initialHeat = 3, initialDuration = 1
const heatLabel = " J", durationLabel = " ms"
const pressure = u.bar(1)

export default function createPowerStroke() {
  const heat = b.choice(energy.map(value => value + heatLabel), initialHeat)
  const pulse = b.choice(duration.map(value => value + durationLabel), initialDuration)
  return pistonStudy({heat,pulse}, values => ({
    pressure, heatJ:energy[values.heat], heatDuration:u.ms(duration[values.pulse]),
  }))
}
