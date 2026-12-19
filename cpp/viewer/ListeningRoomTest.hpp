#pragma once
#include "ListeningRoom.hpp"
#include <cassert>
#include <limits>

inline void checkListeningRoom() {
    using namespace viewer::audio;
    constexpr size_t windowFrames=sampleRate/20, leadFrames=73;
    // With the default geometry the floor path is 246.64 samples
    // longer than the direct one. Its weight spans two adjacent samples.
    constexpr size_t firstReflection=246;
    constexpr float earlyWeight=0.10655f, lateWeight=0.18653f, weightTolerance=1.e-4f;
    constexpr float level=0.25f, tolerance=3.e-6f, overload=1.01f;
    constexpr double maximumEndRatio=1.e-5, frequencyHz=300;
    constexpr size_t midpoint=sampleRate/2, last=sampleRate-1;
    const ListeningRoom room;
    assert(room.render({}).empty());
    assert(room.render(std::array{std::numeric_limits<float>::quiet_NaN()}).empty());
    assert(room.render(std::array{-overload}).empty());
    const auto silence=room.render(std::array{0.f});
    assert(silence.size()==ListeningRoom::tailFrames+1);
    assert(std::all_of(silence.begin(),silence.end(),[](float v){return v==0;}));

    const auto response=room.render(std::array{level});
    const auto hall=ListeningHall{}.render(std::array{level});
    assert(hall.size()==ListeningHall::tailFrames+1 && hall.front()==level);
    assert(std::ranges::any_of(std::span(hall).subspan(response.size()),
                               [](float v){return std::abs(v)>tolerance;}));
    assert(std::abs(hall.back())<tolerance);
    assert(response.size()==silence.size() && response.front()==level);
    for (size_t i=1;i<firstReflection;++i) assert(response[i]==0);
    assert(std::abs(response[firstReflection]/level-earlyWeight)<weightTolerance);
    assert(std::abs(response[firstReflection+1]/level-lateWeight)<weightTolerance);
    double previous=level*level;
    for (size_t start=1;start<response.size();start+=windowFrames) {
        double energy=0;
        for (size_t i=start;i<std::min(start+windowFrames,response.size());++i)
            energy+=response[i]*response[i];
        assert(energy>0 && energy<previous);
        previous=energy;
    }
    assert(previous<maximumEndRatio*level*level && std::abs(response.back())<tolerance);

    // Delayed, inverted and late samples exercise overlap-add across
    // multiple internal FFT blocks, including the final partial block.
    std::vector<float> input(sampleRate);
    input[leadFrames]=input[last]=level;
    input[midpoint]=-level;
    const auto output=room.render(input);
    assert(output.size()==sampleRate+ListeningRoom::tailFrames);
    auto delayed=[&](size_t i,size_t offset) {
        return i>=offset && i-offset<response.size() ? response[i-offset] : 0.f;
    };
    for (size_t i=0;i<output.size();++i) {
        const auto expected=delayed(i,leadFrames)-delayed(i,midpoint)+delayed(i,last);
        assert(std::abs(output[i]-expected)<tolerance);
    }
    for (size_t i=0;i<input.size();++i)
        input[i]=float(std::cos(2*std::numbers::pi*frequencyHz*i/sampleRate));
    const auto loud=room.render(input);
    assert(loud.size()==output.size());
    assert(std::all_of(loud.begin(),loud.end(),[](float v){return std::abs(v)<=1;}));
}
