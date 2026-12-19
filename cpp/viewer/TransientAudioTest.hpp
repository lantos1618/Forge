#pragma once
#include "TransientAudio.hpp"
#include <cassert>

inline void checkTransientAudio() {
    using namespace viewer::audio;
    constexpr size_t quietFrames=sampleRate/2000, maximumFrames=sampleRate/100;
    constexpr float threshold=1.e-5f, signal=0.25f, soft=signal*0.05f, audible=signal*0.07f;
    constexpr size_t blocks=2, block=32, decayFrames=48, attack=6, release=24;
    constexpr double startMs=3, middleMs=4, endMs=6;
    constexpr float tolerance=1.e-6f;

    // A quiet lead-in consumes no part of the active duration budget.
    // Finish can flush a single sample even on a later, empty update.
    TransientCapture brief;
    assert(!brief.add(std::vector<float>(maximumFrames,threshold/2),true));
    assert(!brief.delivered && !brief.add(std::array{-threshold}));
    assert(brief.add({},true) && brief.delivered);
    assert(!brief.add(std::array{signal},true));

    TransientCapture quiet;
    const std::vector<float> almostQuiet(quietFrames-1,soft);
    assert(!quiet.add(std::array{-signal}));
    assert(!quiet.add(almostQuiet));
    assert(!quiet.add(std::array{audible})); // A louder sample interrupts the quiet run.
    assert(!quiet.add(almostQuiet));
    assert(quiet.add(std::array{soft}));
    assert(!quiet.add({},true));
    TransientCapture sustained;
    assert(!sustained.add(std::vector<float>(maximumFrames-1,signal)));
    assert(sustained.add(std::array{signal}));

    // Deliberately vary the source clock across the worker boundary.
    // Taper the two outside edges only, including the appended decay.
    History history;
    const std::vector<float> samples(block,signal),decay(decayFrames,-signal);
    assert(history.append(startMs,middleMs,samples));
    assert(history.append(middleMs,endMs,samples));
    const auto dry=history.snapshot();
    const auto original=dry->pcm;
    TransientAudio player;
    assert(!player.listen({},decay,false));
    const auto take=player.listen(dry,decay,false);
    assert(take && take!=dry && player.listen(dry,decay,false)==take);
    assert(take->pcm.size()==original.size()+decayFrames);
    assert(take->pcm.front()==0 && take->pcm.back()==0);
    assert(std::abs(take->pcm[attack/2]-signal/2)<tolerance);
    assert(std::abs(take->pcm[take->pcm.size()-1-release/2]+signal/2)<tolerance);
    for (size_t i=attack;i<original.size();++i) assert(take->pcm[i]==signal);
    for (size_t i=original.size();i<take->pcm.size()-release;++i) assert(take->pcm[i]==-signal);
    assert(take->endMs()==endMs+decayFrames/framesPerMs);
    auto revisedDecay=decay;
    revisedDecay.front()=signal;
    const auto revised=player.listen(dry,revisedDecay,false);
    assert(revised && revised!=take && revised->pcm[original.size()]==signal);
    assert(take->pcm[original.size()]==-signal && player.listen(dry,revisedDecay,false)==revised);
    revisedDecay.front()=-signal;
    const auto restored=player.listen(dry,revisedDecay,false);
    assert(restored!=revised && restored->pcm==take->pcm && player.listen(dry,decay,false)==restored);

    const auto wet=player.listen(dry,decay,true);
    assert(wet && wet!=restored && player.listen(dry,decay,true)==wet);
    assert(wet->pcm.size()==take->pcm.size()+ListeningRoom::tailFrames);
    assert(wet->intervals.size()==dry->intervals.size()+1);
    assert(wet->frameAt(startMs)==0 && wet->frameAt(middleMs)==block);
    assert(wet->timeAt(original.size())==endMs && wet->frameAt(endMs)==original.size());
    assert(std::abs(wet->frameAt(take->endMs())-take->pcm.size())<frameTolerance);
    assert(std::abs(wet->endMs()-take->endMs()-ListeningRoom::tailFrames/framesPerMs)<frameTolerance);
    assert(std::any_of(wet->pcm.begin()+take->pcm.size(),wet->pcm.end(),
                       [=](float value){return std::abs(value)>tolerance;}));
    const auto replacement=recorded(samples);
    const auto next=player.listen(replacement,decay,true);
    assert(next && next!=wet && next->pcm.size()==block+decayFrames+ListeningRoom::tailFrames);
    const auto noDecay=player.listen(replacement,{},true);
    assert(noDecay && noDecay!=next && noDecay->pcm.size()==block+ListeningRoom::tailFrames);
    const auto plain=player.listen(replacement,{},false);
    assert(plain && plain->pcm.size()==block && plain->endMs()==replacement->endMs());
    assert(plain->intervals.size()==replacement->intervals.size());
    assert(history.snapshot()==dry && dry->pcm==original && dry->endMs()==endMs);
    assert(dry->intervals.size()==blocks && dry->frameAt(middleMs)==block);

    // A continuously sampled pressure probe must give the same mic signal
    // when streamed in small, uneven pieces as it does on a single bake.
    constexpr CameraWave::Position offset{0.16,0.09,0.1};
    constexpr size_t packetSizes[]={9,31,7,15,91,22};
    History feed;
    std::vector<float> heard;
    size_t emitted=0;
    for (const auto n:packetSizes) {
        std::vector<float> part(n,(emitted%2 ? -signal : signal));
        assert(feed.append(emitted/framesPerMs,(emitted+n)/framesPerMs,part));
        emitted+=n;
        auto packet=player.stream(feed,offset,n==packetSizes[std::size(packetSizes)-1]);
        heard.insert(heard.end(),packet.begin(),packet.end());
    }
    const auto probeTrack=player.listen(feed.snapshot(),{},false,offset,false);
    assert(probeTrack && heard==probeTrack->pcm);
    feed.truncate(packetSizes[0]/framesPerMs);
    const auto after=player.stream(feed,offset,true);
    assert(after==player.listen(feed.snapshot(),{},false,offset,false)->pcm);
    assert(feed.append(endMs,endMs+frameTolerance+block/framesPerMs,samples));
    assert(player.stream(feed,offset,true)==player.wave()->render(samples));
}
