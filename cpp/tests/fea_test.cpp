#include "cad/fea.hpp"

#include <cmath>
#include <iostream>
#include <stdexcept>

namespace {
using namespace cad;
using namespace cad::literals;
using namespace cad::fea;
using BC = BoundaryCondition;
using Kind = BC::Kind;
constexpr Material aluminium{.density=2700_kg_m3, .youngsModulus=68.9_GPa,
                             .poissonsRatio=0.33, .yieldStrength=276_MPa};
constexpr double lengthM = 0.024, sideM = 0.008, forceN = 150;
constexpr double young = aluminium.youngsModulus.si;
constexpr double nu = aluminium.poissonsRatio;
constexpr double tolerance = 1e-7;

void require(bool ok, const char* why) {
    if (!ok) throw std::runtime_error(why);
}
void near(double x, double expected, const char* why) {
    require(std::abs(x-expected) <= std::abs(expected)*tolerance, why);
}
template<class Error = std::invalid_argument, class F>
void rejects(F f, const char* why) {
    try { f(); }
    catch (const Error&) { return; }
    throw std::runtime_error(why);
}

void bar() {
    const auto r = solveBar(24_mm,8_mm,8_mm,aluminium,150_N,12);
    const double stress = forceN / (sideM * sideM);
    const double extension = lengthM * stress / young;
    near(r.endDisplacement,extension,"Axial extension");
    near(r.displacement.back().y,-nu * sideM * stress / young,"Poisson contraction");
    near(r.maxVonMises,stress,"Peak stress");
    near(r.safetyFactor,aluminium.yieldStrength.si/stress,"Safety factor");
    require(r.passed && r.nodeCount == 325 && r.elementCount == 1152,"Bar topology or FoS");
    for (double vm : r.elementVonMises) near(vm,stress,"Constant element stress");
    for (double vm : r.nodalVonMises) near(vm,stress,"Projected nodal stress");
    for (double sx : r.nodalAxialStress) near(sx,stress,"Projected axial stress");
    require(r.iterations > 0 && r.relativeResidual <= Options{}.tolerance,"Residual convergence");
    const auto reverse = solveBar(lengthM,sideM,sideM,aluminium,-forceN);
    near(reverse.endDisplacement,-extension,"Compression");
    for (double sx : reverse.nodalAxialStress) near(sx,-stress,"Signed compression");
    const auto unloaded = solveBar(lengthM,sideM,sideM,aluminium,0);
    require(unloaded.iterations == 0 && std::isinf(unloaded.safetyFactor) &&
            unloaded.maxDisplacement == 0,"Zero load");
    std::cout << "Tet4 bar: " << r.elementCount << " elements, " << r.iterations
              << " PCG iterations, relative residual " << r.relativeResidual
              << ", extension " << r.endDisplacement << " m, stress " << r.maxVonMises << " Pa\n";
}

void cantilever() {
    constexpr Index through = 6, span = 6, resolution = span*through;
    constexpr double length = span*sideM;
    constexpr double inertia = sideM*sideM*sideM*sideM/12;
    constexpr double idealTip = -forceN*length*length*length/(3*young*inertia);
    constexpr double bendingTolerance = 0.15; // Linear Tet4 is stiff on coarse bending meshes.
    const auto bending = [&](Index n) {
        return solveBar(length,sideM,sideM,aluminium,forceN,n,BarLoad::Cantilever);
    };
    const auto r = bending(resolution);
    const auto coarse = bending(resolution/2);
    require(r.nx==resolution && r.ny==through && r.nz==through,"Cantilever mesh dimensions");
    require(r.relativeResidual<=Options{}.tolerance,"Cantilever residual convergence");
    require(std::abs(r.endDisplacement/idealTip-1)<bendingTolerance &&
            std::abs(r.endDisplacement-idealTip)<std::abs(coarse.endDisplacement-idealTip),
            "Cantilever tip should approach the beam estimate with refinement");
    const auto node = [&](Index x, Index y, Index z) { return x+(r.nx+1)*(y+(r.ny+1)*z); };
    for (Index y=0; y<=r.ny; ++y)
        for (Index z=0; z<=r.nz; ++z) {
            require(norm(r.displacement.at(node(0,y,z)))==0,"Entire root must be clamped");
            require(r.displacement.at(node(r.nx,y,z)).z<0,"Positive transverse load bends down");
        }
    require(r.nodalAxialStress.at(node(through,through/2,through))>0 &&
            r.nodalAxialStress.at(node(through,through/2,0))<0,"Tension above, compression below");
    const auto unloaded = solveBar(length,sideM,sideM,aluminium,0,resolution/2,BarLoad::Cantilever);
    require(unloaded.maxDisplacement==0 && unloaded.maxVonMises==0,"Unloaded cantilever");
    std::cout << "Tet4 cantilever tip " << r.endDisplacement << " m, beam estimate " << idealTip << " m\n";
}

void simplex() {
    enum : Tag { Base, Tip, OuterFace, X0, Y0, Z0 };
    TetMesh mesh;
    mesh.nodes = {{0,0,0},{sideM,0,0},{0,sideM,0},{0,0,sideM}};
    mesh.elements = {{{0,1,2,3}}};
    mesh.taggedNodes[Base] = {0,2,3};
    mesh.taggedNodes[Tip] = {1};
    mesh.taggedNodes[X0] = {0,2,3};
    mesh.taggedNodes[Y0] = {0,1,3};
    mesh.taggedNodes[Z0] = {0,1,2};
    mesh.taggedFaces[OuterFace] = {{1,2,3}};
    const std::vector<BC> shear{{Kind::FixXYZ,Base},{Kind::Force,Tip,{0,1,0},forceN}};
    const auto s = solveLinearStatic(mesh,aluminium,shear,{.targetSafetyFactor=100});
    const double tau = 6*forceN/(sideM*sideM);
    near(s.maxVonMises,std::sqrt(3.0)*tau,"Pure shear");
    near(s.displacement[1].y,sideM*tau*2*(1+nu)/young,"Shear displacement");
    require(!s.passed,"Target FoS");
    const auto gravity = solveLinearStatic(mesh,aluminium,{{Kind::FixXYZ,Base},
        {Kind::Gravity,0,{0,-1,0},9.81}});
    const double weight = aluminium.density.si * 9.81 * sideM*sideM*sideM / 6;
    near(gravity.displacement[1].y,-s.displacement[1].y*weight/(4*forceN),"Body force");
    const double pressure = 1e6;
    std::vector<BC> hydro{{Kind::FixX,X0},{Kind::FixY,Y0},{Kind::FixZ,Z0},
                          {Kind::Pressure,OuterFace,{},pressure}};
    const auto h = solveLinearStatic(mesh,aluminium,hydro);
    near(h.displacement[1].x,-pressure*(1-2*nu)*sideM/young,"Face pressure");
    require(h.maxVonMises < pressure*tolerance,"Hydrostatic stress");
    auto combined = hydro;
    combined.push_back({Kind::Force,Tip,{1,0,0},forceN});
    rejects<std::runtime_error>([&] {
        solveLinearStatic(mesh,aluminium,combined,{.maxIterations=1});
    },"Early PCG termination");
    rejects([&] { solveLinearStatic(mesh,aluminium,{{Kind::Pressure,Base,{},pressure}}); },
            "Missing face tag");
    rejects([&] { solveLinearStatic(mesh,aluminium,{}); },"Missing supports");
    rejects([&] { solveLinearStatic(mesh,aluminium,{{Kind::FixXYZ,Tip}}); },"Free rotations");
    mesh.nodes[3] = mesh.nodes[0];
    rejects([&] { solveLinearStatic(mesh,aluminium,shear); },"Singular tetrahedron");
}
} // namespace

int main() {
    try {
        bar();
        cantilever();
        simplex();
        auto invalid = aluminium;
        invalid.poissonsRatio = 0.5;
        rejects([&] { solveBar(lengthM,sideM,sideM,invalid,forceN); },"Incompressible limit");
        rejects([&] { solveBar(lengthM,sideM,sideM,aluminium,forceN,0); },"Empty mesh");
        return 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
