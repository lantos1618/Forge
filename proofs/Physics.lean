import Std

/-!
Exact algebra behind selected Forge updates. See docs/physics.md for the
corresponding functions, assumptions and numerical tests. Rat is exact.
The implicit solves below are specified by their equations after clearing
the denominators. This file does not parse or execute C++, TypeScript or GPU
code. In particular there is no claim about roundoff or experimental fit.
-/
namespace Forge

/-- Twice the square of the von Mises stress, with a symmetric stress tensor.
    engine/materials/fea_tet4.cpp, elementStress. -/
def mises2 (x y z xy yz zx : Rat) : Rat :=
  (x-y)^2 + (y-z)^2 + (z-x)^2 + 6*(xy^2 + yz^2 + zx^2)

/-- Adding a uniform diagonal stress cancels in the equivalent stress.
    Signed axial stress still changes. -/
theorem hydrostaticShift (x y z xy yz zx p : Rat) :
    mises2 (x+p) (y+p) (z+p) xy yz zx = mises2 x y z xy yz zx := by
  unfold mises2
  grind

/-- Twice the mechanical energy at displacement x from the spring rest point. -/
def energy2 (m k x v : Rat) : Rat := m*v^2 + k*x^2

/-- engine/physics/physics_xpbd.cpp, Slide::integrate, no active stop.
    The applied impulse j includes the dry friction impulse. The last two
    squares on the left are numerical losses even when c is zero. -/
theorem slideWork (m k c h x v u j : Rat)
    (solve : (m+h*(c+h*k))*u = m*v + j - h*k*x) :
    energy2 m k (x+h*u) u + 2*h*c*u^2 + m*(u-v)^2 + k*(h*u)^2 =
      energy2 m k x v + 2*j*u := by
  unfold energy2
  grind

/-- Slide::integrate, stop branch. The correction velocity w reaches the
    bound in one step. The final velocity b may instead include rebound.
    Stop impulse uses both, while the dashpot uses w. -/
theorem stopMomentum (m k c h x v u w b j : Rat)
    (solve : (m+h*(c+h*k))*u = m*v + j - h*k*x) :
    let stop := (m+h*(c+h*k))*(w-u) + m*(b-w)
    m*(b-v) = j - h*(k*(x+h*w) + c*w) + stop := by
  dsimp
  grind

/-- engine/include/cad/qev.hpp, Valve::exchange. At fixed volumes the
    pressure sensitivities a and b convert transferred joules to pascals.
    A transfer bounded by the pressure gap cannot reverse the ordering. -/
theorem valveNoOvershoot (high low a b requested : Rat)
    (pos : 0 < a+b) :
    let e := min ((high-low)/(a+b)) requested
    low + e*b ≤ high - e*a := by
  let cap := (high-low)/(a+b)
  have limited : min cap requested ≤ cap := by
    change (if cap ≤ requested then cap else requested) ≤ cap
    split <;> grind
  have bound := Rat.mul_le_mul_of_nonneg_right limited (Rat.le_of_lt pos)
  unfold cap at bound
  rw [Rat.div_mul_cancel (Rat.ne_of_gt pos)] at bound
  grind

/-- sdk/Diaphragm.ts, membrane, yielding branch. The radial correction
    moves the trial stress to the updated linear hardening surface.
    The fracture criterion is outside this calculation. -/
theorem membraneReturn (trial yield0 hardening plastic strain : Rat)
    (den : trial + hardening*strain ≠ 0) :
    let fraction := (trial - (yield0 + hardening*plastic))/(trial + hardening*strain)
    trial*(1-fraction) = yield0 + hardening*(plastic + fraction*strain) := by
  have step := Rat.div_mul_cancel (a := trial - (yield0 + hardening*plastic)) den
  grind

/-- sdk/EngineCycle.ts, chargeStep and integrate, and sdk/V8Cycle.ts,
    advanceCharge. mid is the gas energy after the first volume change.
    heat and net inward enthalpy act at fixed mid-volume. -/
theorem chargeBalance (start mid finish heat enthalpy ambient dV : Rat) :
    let after := mid + heat + enthalpy
    let work := (start-mid) + (after-finish)
    let shaft := work - ambient*dV
    finish + shaft + ambient*dV = start + heat + enthalpy := by
  dsimp
  grind

/-- engine/include/cad/manifold_adaptive.inc, mergeDeltas. The first
    signed transfer to a slow volume is pending until the second step.
    Use one conserved component, in base-cell volume units. Summing over
    its n identical slots cancels the two changes on the fast side. -/
theorem deferredFlux (fine coarse pending current n : Rat) (slots : n ≠ 0) :
    let fineNext := fine - pending - current
    let coarseNext := coarse + (current + pending)/n
    fineNext + n*coarseNext = fine + n*coarse := by
  have scaled := Rat.div_mul_cancel (a := current + pending) slots
  grind

/-- engine/include/cad/wave_beam.hpp, BeamState::step. h is HALF the
    substep, u the midpoint speed, f the projected pressure load. Damping
    plus the change in stored energy equals work at the moving wall. -/
theorem beamWork (m k c h x v u f : Rat)
    (solve : (m+h*(c+h*k))*u = m*v + h*(f-k*x)) :
    energy2 m k (x+2*h*u) (2*u-v) + 4*h*c*u^2 =
      energy2 m k x v + 4*h*f*u := by
  unfold energy2
  grind

end Forge
