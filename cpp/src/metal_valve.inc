// Embedded after the Metal standard library. See metal_valve.hpp for the
// host layout and cad/qev.hpp for the double-precision reference.
R"MSL(
constant float valveAirR=287.05f;
constant float valveMaxTurnover=0.1f, valveMaxSweep=0.05f;
constant float valveSubstepLimit=1000000.f;
constant float valveEpsilon=1.1920928955078125e-7f;
constant float valveSeriesLimit=0.0625f;
constant uint valvePort=0, valveLip=1, valveOutlet=2;

struct ValveParams {
    float supply, ambient, gamma, pilotArea, ramArea, seatArea, annulus;
    float inletArea, ventArea, pilotLength, ramLength, deadVolume;
    float maxLipGap, lipStiffness, discharge, pilotTemperature, ramTemperature;
    float pilotRestVolume, ramRestVolume, cp, criticalRatio;
};
struct ValveState {
    float pilotForce, ramForce, pilotPressure, ramPressure, pilotMass, ramMass;
    float pilotTemperature, ramTemperature, pilotVolume, ramVolume;
    float pilotStiffness, ramStiffness, lipGap, lift;
    float pilotPressureTail, ramPressureTail, pilotMassTail, ramMassTail;
    uint invalid;
};
struct ValveFlux {
    float mass, energy, momentum, inlet, vent, transfer;
};
struct ValveCell {
    float pressure, temperature, mass, volume, pressureTail, massTail;
};

inline bool valvePositive(float x) { return x>0 && isfinite(x); }
inline bool valveValid(ValveCell c) {
    return valvePositive(c.pressure) && valvePositive(c.temperature) && valvePositive(c.mass)
        && valvePositive(c.volume) && isfinite(c.pressureTail) && isfinite(c.massTail);
}

// TwoSum stores the part of a pressure or mass transfer that did not fit
// in the high word. Compile with safe math so these differences survive.
inline void valveAdd(thread float& value,thread float& tail,float change) {
    const float sum=value+change;
    const float added=sum-value;
    const float low=tail+((value-(sum-added))+(change-added));
    value=sum+low;
    tail=low-(value-sum);
}

// (1+x)^n - 1. A binomial expansion near zero avoids cancellation in
// slow unchoked flow, adiabatic sweeps and tiny fractions of donor mass.
inline float valvePowerChange(float x,float n) {
    if (abs(x)>valveSeriesLimit || abs(x*n)>valveSeriesLimit) return pow(1.f+x,n)-1.f;
    float term=1.f+(n-5.f)*x/6.f;
    term=1.f+(n-4.f)*x*term/5.f;
    term=1.f+(n-3.f)*x*term/4.f;
    term=1.f+(n-2.f)*x*term/3.f;
    term=1.f+(n-1.f)*x*term/2.f;
    return n*x*term;
}

inline void valveSweep(thread ValveCell& gas,float volume,float gamma) {
    if (volume==gas.volume) return;
    const float relative=(gas.volume-volume)/volume;
    valveAdd(gas.pressure,gas.pressureTail,gas.pressure*valvePowerChange(relative,gamma));
    gas.volume=volume;
    gas.temperature=gas.pressure*volume/(valveAirR*gas.mass);
}

inline float valveGap(constant ValveParams& cfg,float dp) {
    return clamp(dp*cfg.annulus/cfg.lipStiffness,0.f,cfg.maxLipGap);
}
inline float valvePerimeter(float area) { return sqrt(4.f*M_PI_F*area); }
inline float valveCurtain(constant ValveParams& cfg,float lift) {
    return min(cfg.seatArea,valvePerimeter(cfg.seatArea)*lift);
}
inline float valveLipArea(constant ValveParams& cfg,float dp) {
    return min(cfg.annulus,valvePerimeter(cfg.pilotArea)*valveGap(cfg,dp));
}

// A sonic throat limits the pressure ratio. The same enthalpy fraction
// determines the gas velocity and the axial momentum supplied to the grid.
inline float valveRate(constant ValveParams& cfg,float high,float dp,float temperature,
                       float area,thread float& kinetic) {
    const float sonicDrop=1.f-cfg.criticalRatio;
    const float drop=min(sonicDrop,dp/high);
    // At the critical ratio, T*/T0 = 2/(gamma+1). The sonic branch
    // needs no fractional power for either the predictor or midpoint.
    kinetic=drop==sonicDrop ? (cfg.gamma-1.f)/(cfg.gamma+1.f)
                            : -valvePowerChange(-drop,(cfg.gamma-1.f)/cfg.gamma);
    const float velocity=sqrt(2.f*cfg.cp*temperature*kinetic);
    const float density=high*(1.f-drop)/(valveAirR*temperature*(1.f-kinetic));
    return cfg.discharge*area*density*velocity;
}

inline void valveDeposit(thread ValveCell& gas,float mass,float pressure) {
    if (gas.volume==0) return; // prescribed temperature and pressure reservoir
    valveAdd(gas.mass,gas.massTail,mass);
    valveAdd(gas.pressure,gas.pressureTail,pressure);
    gas.temperature=gas.pressure*gas.volume/(valveAirR*gas.mass);
}

// Return signed kilograms. Only the compliant lip is a check valve.
inline float valveExchange(thread ValveCell& a,thread ValveCell& b,constant ValveParams& cfg,
                           float area,float dt,uint path,thread ValveFlux& flux) {
    const float delta=(a.pressure-b.pressure)+(a.pressureTail-b.pressureTail);
    const bool reverse=delta<0;
    if (path==valveLip && reverse) return 0;
    ValveCell donor=reverse ? b : a;
    ValveCell receiver=reverse ? a : b;
    const float dp=abs(delta);
    // The outlet pressure measurement is FP32. The other two pressure
    // differences retain the compensated low words up to equilibrium.
    const float tolerance=path==valveOutlet ? 0.5f*valveEpsilon : 8.f*valveEpsilon*valveEpsilon;
    if (dp<=tolerance*donor.pressure) return 0;
    if (path==valveLip) area=valveLipArea(cfg,dp);
    if (!area) return 0;

    const float sa=donor.volume>0 ? (cfg.gamma-1.f)/donor.volume : 0.f;
    const float sb=receiver.volume>0 ? (cfg.gamma-1.f)/receiver.volume : 0.f;
    const float equal=dp/(sa+sb);
    float kinetic=0;
    const float rate=valveRate(cfg,donor.pressure,dp,donor.temperature,area,kinetic);
    const float midpoint=0.5f*min(equal,dt*rate*cfg.cp*donor.temperature);
    const float high=donor.pressure-midpoint*sa;
    const float difference=dp-midpoint*(sa+sb);
    const float temp=donor.temperature*(1.f+valvePowerChange(-midpoint*sa/donor.pressure,
                                                             (cfg.gamma-1.f)/cfg.gamma));
    if (path==valveLip) area=valveLipArea(cfg,difference);
    const float flow=valveRate(cfg,high,difference,temp,area,kinetic);
    const float energy=min(equal,dt*flow*cfg.cp*temp);
    // For a finite donor, U/U0 = (m/m0)^gamma during adiabatic discharge.
    const float mass=sa>0 ? -donor.mass*valvePowerChange(-energy*sa/donor.pressure,1.f/cfg.gamma)
                          : energy/(cfg.cp*donor.temperature);
    const float direction=reverse ? -1.f : 1.f;
    if (path==valveOutlet && mass>0) {
        flux.mass+=direction*mass;
        flux.energy+=direction*energy;
        flux.momentum+=direction*sqrt(2.f*mass*energy*kinetic);
    }
    valveDeposit(donor,-mass,-energy*sa);
    valveDeposit(receiver,mass,energy*sb);
    a=reverse ? receiver : donor;
    b=reverse ? donor : receiver;
    return direction*mass;
}

// During isolated choked discharge at fixed volume, write r=m/m0,
// j=(gamma-1)/2. Then dr/dt=-(mdot0/m0)*r^(1+j) and P/P0=r^gamma.
// Integrate mass, enthalpy and sonic momentum over the whole interval.
// The full split solver handles a moving lip, flow reversal or a transition
// to subsonic flow. Volume work is still split around this interval.
struct SonicLoss { float mass,pressure,momentum; };
inline SonicLoss sonicLoss(ValveCell donor,constant ValveParams& cfg,float area,float h) {
    const float j=0.5f*(cfg.gamma-1.f);
    const float sonic=sqrt(cfg.gamma*valveAirR*donor.temperature/(1.f+j));
    const float rate=cfg.discharge*area*cfg.criticalRatio*(1.f+j)*sonic/donor.volume;
    const float x=j*h*rate;
    const float dm=-donor.mass*valvePowerChange(x,-1.f/j);
    const float dp=-donor.pressure*valvePowerChange(x,-cfg.gamma/j);
    const float impulse=-donor.mass*sonic*valvePowerChange(x,-(1.f+j)/j)/(1.f+j);
    return {dm,dp,impulse};
}

inline bool isolatedDischarge(thread ValveCell& pilot,thread ValveCell& ram,thread ValveCell& outlet,
                              constant ValveParams& cfg,float exhaust,float h,thread ValveFlux& flux) {
    if (pilot.pressure>=ram.pressure || pilot.pressure*cfg.criticalRatio<=cfg.ambient ||
        ram.pressure*cfg.criticalRatio<=outlet.pressure || exhaust<=0) return false;
    const auto a=sonicLoss(pilot,cfg,cfg.ventArea,h);
    const auto b=sonicLoss(ram,cfg,exhaust,h);
    const float endRam=ram.pressure-b.pressure;
    const float outletGain=b.pressure*ram.volume/outlet.volume;
    // Both donors cool monotonically. Even the initial pilot pressure
    // must be below the final cylinder pressure for the check to hold.
    if (pilot.pressure>=endRam || (pilot.pressure-a.pressure)*cfg.criticalRatio<cfg.ambient ||
        endRam*cfg.criticalRatio<outlet.pressure+outletGain) return false;
    valveDeposit(pilot,-a.mass,-a.pressure);
    valveDeposit(ram,-b.mass,-b.pressure);
    valveDeposit(outlet,b.mass,outletGain);
    flux.vent+=a.mass;
    flux.mass+=b.mass;
    flux.energy+=b.pressure*ram.volume/(cfg.gamma-1.f);
    flux.momentum+=b.momentum;
    return true;
}

inline void loadValve(thread ValveState& v,constant ValveParams& cfg,float portPressure) {
    const float across=(v.pilotPressure-v.ramPressure)+(v.pilotPressureTail-v.ramPressureTail);
    const float seat=(v.ramPressure-portPressure)+v.ramPressureTail;
    v.pilotForce=across*cfg.pilotArea+seat*cfg.seatArea;
    v.ramForce=((v.ramPressure-cfg.ambient)+v.ramPressureTail)*cfg.ramArea;
    if (!valvePositive(portPressure) || !isfinite(v.pilotForce) || !isfinite(v.ramForce)) v.invalid=1;
}

inline ValveFlux tickValve(thread ValveState& v,constant ValveParams& cfg,float pilotTravel,
                           float ramTravel,float dt,bool supplying,float portPressure,
                           float portTemperature,float portVolume,float portFraction) {
    ValveFlux flux{};
    if (v.invalid) return flux;
    const float lift=max(0.f,-pilotTravel);
    const float length=cfg.ramLength+ramTravel;
    // At the design pose, use the very same rounded volume as the CPU.
    // Re-multiplying rounded area and length can create a false startup flow.
    const float nextPilot=lift==0 ? cfg.pilotRestVolume : cfg.pilotArea*(cfg.pilotLength-lift);
    const float nextRam=(ramTravel==0 ? cfg.ramRestVolume : cfg.ramArea*length+cfg.deadVolume)
                       +cfg.annulus*lift;
    ValveCell pilot{v.pilotPressure,v.pilotTemperature,v.pilotMass,v.pilotVolume,
                    v.pilotPressureTail,v.pilotMassTail};
    ValveCell ram{v.ramPressure,v.ramTemperature,v.ramMass,v.ramVolume,
                  v.ramPressureTail,v.ramMassTail};
    ValveCell feed{cfg.supply,cfg.pilotTemperature,0,0,0,0};
    ValveCell ambient{cfg.ambient,cfg.ramTemperature,0,0,0,0};
    ValveCell outlet{portPressure,portTemperature,portVolume*portPressure/(valveAirR*portTemperature),
                     portVolume,0,0};
    if (!isfinite(pilotTravel) || !valvePositive(length) || !valvePositive(nextPilot)
        || !valvePositive(nextRam) || !(dt>=0 && isfinite(dt))
        || !(portFraction>=0 && portFraction<=1) || !valveValid(outlet)
        || !valveValid(pilot) || !valveValid(ram) || !valvePositive(cfg.supply)
        || !valvePositive(cfg.gamma-1.f) || !valvePositive(cfg.cp)) {
        v.invalid=1;
        return flux;
    }

    const float startLift=v.lift<0 ? max(0.f,(cfg.pilotRestVolume-v.pilotVolume)/cfg.pilotArea) : v.lift;
    const float minPilot=min(pilot.volume,nextPilot), minRam=min(ram.volume,nextRam);
    const float swept=max(abs(nextPilot-pilot.volume)/minPilot,abs(nextRam-ram.volume)/minRam);
    const float hottest=max(max(pilot.temperature,ram.temperature),max(feed.temperature,ambient.temperature));
    const float speed=sqrt(cfg.gamma*valveAirR*hottest);
    const float lip=min(cfg.annulus,valvePerimeter(cfg.pilotArea)*cfg.maxLipGap);
    const float pilotPorts=lip+(supplying ? cfg.inletArea : cfg.ventArea);
    const float ramPorts=lip+valveCurtain(cfg,max(lift,startLift));
    const float turnover=dt*speed*cfg.discharge*max(pilotPorts/minPilot,ramPorts/minRam);
    const float intervals=dt>0 ? ceil(max(1.f,max(swept/valveMaxSweep,turnover/valveMaxTurnover))) : 1.f;
    if (!(intervals<=valveSubstepLimit) || !isfinite(swept) || !isfinite(turnover)) {
        v.invalid=1;
        return flux;
    }
    const float h=dt/intervals;
    if (dt>0 && h*0.5f==0) {
        v.invalid=1;
        return flux;
    }
    for (uint i=0;dt>0 && i<uint(intervals);++i) {
        const float t=(float(i)+0.5f)/intervals;
        valveSweep(pilot,mix(v.pilotVolume,nextPilot,t),cfg.gamma);
        valveSweep(ram,mix(v.ramVolume,nextRam,t),cfg.gamma);
        const float exhaust=valveCurtain(cfg,mix(startLift,lift,t))*portFraction;
        // Symmetric splitting around the one-way internal flow.
        const bool isolated=!supplying && isolatedDischarge(pilot,ram,outlet,cfg,exhaust,h,flux);
        for (uint side=0;!isolated && side<2;++side) {
            if (supplying) flux.inlet+=valveExchange(feed,pilot,cfg,cfg.inletArea,h*0.5f,valvePort,flux);
            else flux.vent+=valveExchange(pilot,ambient,cfg,cfg.ventArea,h*0.5f,valvePort,flux);
            if (exhaust>0) valveExchange(ram,outlet,cfg,exhaust,h*0.5f,valveOutlet,flux);
            if (!side) flux.transfer+=valveExchange(pilot,ram,cfg,0,h,valveLip,flux);
        }
        if (!valveValid(pilot) || !valveValid(ram) || !valveValid(outlet)) {
            v.invalid=1;
            return ValveFlux{};
        }
    }
    valveSweep(pilot,nextPilot,cfg.gamma);
    valveSweep(ram,nextRam,cfg.gamma);
    if (!valveValid(pilot) || !valveValid(ram) || !isfinite(flux.mass)
        || !isfinite(flux.energy) || !isfinite(flux.momentum) || !isfinite(flux.inlet)
        || !isfinite(flux.vent) || !isfinite(flux.transfer)) {
        v.invalid=1;
        return ValveFlux{};
    }
    v.pilotPressure=pilot.pressure; v.ramPressure=ram.pressure;
    v.pilotPressureTail=pilot.pressureTail; v.ramPressureTail=ram.pressureTail;
    v.pilotMass=pilot.mass; v.ramMass=ram.mass;
    v.pilotMassTail=pilot.massTail; v.ramMassTail=ram.massTail;
    v.pilotTemperature=pilot.temperature; v.ramTemperature=ram.temperature;
    v.pilotVolume=nextPilot; v.ramVolume=nextRam;
    v.pilotStiffness=cfg.gamma*(pilot.pressure*cfg.pilotArea*cfg.pilotArea/nextPilot+
                                ram.pressure*cfg.annulus*cfg.annulus/nextRam);
    v.ramStiffness=cfg.gamma*ram.pressure*cfg.ramArea*cfg.ramArea/nextRam;
    v.lift=lift;
    v.lipGap=valveGap(cfg,(pilot.pressure-ram.pressure)+(pilot.pressureTail-ram.pressureTail));
    loadValve(v,cfg,outlet.pressure);
    if (!valvePositive(v.pilotStiffness) || !valvePositive(v.ramStiffness)) v.invalid=1;
    return flux;
}
)MSL"
