#include "MechanismTape.hpp"
#include <cassert>
#include <cstdio>

namespace {
using cad::mechanism::State;
constexpr int duration=12000, middle=duration/2;
constexpr std::size_t gridCells=23*23*28, channels=5, airSamples=480;
constexpr double ambient=1.e5;
constexpr auto success="Mechanism capture passed for timeline lookup, endpoint retention, stress, chamber and air replay";
}
int main() {
    viewer::MechanismTape tape;
    for (int i=0;i<=duration;++i) {
        auto sample=std::make_shared<State>();
        sample->bodies.emplace_back().translation.x=i;
        sample->joints.emplace_back().pressure=ambient+i;
        sample->coils.emplace_back().stress=i;
        tape.append(i,std::move(sample));
    }
    const auto last=tape.size()-1;
    assert(last<duration && tape.time(0)==0 && tape.time(last)==duration);
    assert(tape.indexAt(-1)==0 && tape.indexAt(duration+1)==last);
    const auto i=tape.indexAt(middle);
    assert(tape.time(i)<=middle && tape.time(i+1)>middle);
    for (std::size_t j=0;j<=last;++j) {
        const auto& state=tape.state(j);
        assert(tape.indexAt(tape.time(j))==j);
        assert(state.bodies.front().translation.x==tape.time(j));
        assert(state.joints.front().pressure==ambient+tape.time(j));
        assert(state.coils.front().stress==tape.time(j));
    }
    tape.clear();
    assert(!tape.size());
    auto first=std::make_shared<State>();
    first->air.emplace().field.resize(gridCells*channels);
    tape.append(0,first);
    for (std::size_t j=1;j<airSamples;++j) {
        auto sample=std::make_shared<State>(*first);
        sample->air->field.front()=float(j);
        tape.append(j,std::move(sample));
    }
    assert(&tape.state(0)==first.get() && tape.size()<airSamples);
    assert(tape.state(tape.size()-1).air->field.front()==airSamples-1);
    std::puts(success);
}
