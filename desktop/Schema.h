#pragma once
#import <Foundation/Foundation.h>

// Property names in the model worker's response.
namespace field {
inline NSString *const dimensionless=@"dimensionless", *const volume=@"volume", *const volumeData=@"volumeData";
inline NSString *const outputIntervalMs=@"outputIntervalMs";
inline NSString *const initialBatchMs=@"initialBatchMs";
inline NSString *const shape=@"shape", *const lowerMM=@"lowerMM", *const upperMM=@"upperMM", *const pressureMax=@"pressureMax";
inline NSString *const peakPressure=@"peakPressure", *const meanReacted=@"meanReacted";
inline NSString *const playbackUI=@"playbackUI", *const panels=@"panels", *const title=@"title";
inline NSString *const placement=@"placement", *const widget=@"widget";
inline NSString *const tools = @"tools", *const toolID = @"id", *const label = @"label", *const scope = @"scope";
inline NSString *const part = @"part", *const data = @"data", *const message = @"message", *const extension = @"extension";
inline NSString *const parts = @"parts", *const path = @"path", *const color = @"color";
inline NSString *const materialLabel = @"materialLabel";
inline NSString *const triangles = @"triangles", *const edges = @"edges", *const grams = @"grams";
inline NSString *const motion = @"motion", *const names = @"names", *const offset = @"offset";
inline NSString *const axis = @"axis", *const samples = @"samples", *const velocity = @"velocity";
inline NSString *const scale = @"playbackScale", *const poses = @"poses", *const bodies = @"bodies";
inline NSString *const audioWav = @"audioWav", *const audioHz = @"audioHz", *const audioPCM = @"audioPCM";
inline NSString *const audioStart = @"audioStartMs", *const audioEnd = @"audioEndMs";
inline NSString *const audioScale = @"audioScale", *const audioLabel = @"audioLabel";
inline NSString *const physicalWav=@"audioPhysicalWav", *const physicalHz=@"audioPhysicalHz";
inline NSString *const transient=@"audioTransient", *const tailWav=@"audioTailWav";
inline NSString *const probePosition=@"audioProbeM";
inline NSString *const sourcesM=@"audioSourcesM", *const sourcesWav=@"audioSourcesWav", *const sourcesPCM=@"audioSourcesPCM";
inline NSString *const physicalPCM=@"audioPhysicalPCM", *const physicalStart=@"audioPhysicalStartMs";
inline NSString *const modes=@"modalSpectrum", *const frequencies=@"frequenciesHz";
inline NSString *const chamberTrace = @"chamberTrace"; // alternating simulation ms, absolute Pa
inline NSString *const chambers=@"chambers", *const baseM=@"baseM", *const radiusM=@"radiusM";
inline NSString *const lengthM=@"lengthM", *const pressurePa=@"pressurePa";
inline NSString *const live = @"live", *const sample = @"sample", *const done = @"done", *const gas = @"gas";
inline NSString *const rotation = @"rotation", *const translation = @"translation", *const replacement = @"replacement";
inline NSString *const angle = @"angleDeg", *const rpm = @"rpm", *const stroke = @"stroke", *const torque = @"torqueNm";
inline NSString *const spark = @"spark", *const vectors = @"vectors", *const maxSpeed = @"maxSpeed";
inline NSString *const pressure = @"pressureBar", *const temperature = @"temperatureK", *const stress = @"peakStress";
inline NSString *const load = @"loadN", *const yieldStress = @"yieldStress";
inline NSString *const runMode = @"runMode";
inline NSString *const crankHandle = @"crankHandle", *const preview = @"preview";
inline NSString *const analysis=@"analysis", *const resolution=@"resolution", *const solveMs=@"solveMs", *const cached=@"cached";
inline NSString *const steps=@"steps", *const advancedMs=@"advancedMs";
inline NSString *const checkpoint=@"checkpoint", *const checkpointID=@"id", *const oldest=@"oldest", *const inputs=@"inputs";
inline NSString *const resumeFrom=@"resumeFrom", *const restored=@"restored";
inline NSString *const stressRatios=@"stressRatios";
inline NSString *const kind=@"kind", *const equilibrium=@"equilibrium";
inline NSString *const readouts=@"readouts", *const readoutKey=@"field", *const digits=@"digits", *const multiplier=@"scale";
inline NSString *const phaseLabel=@"phaseLabel";
enum class RunMode:NSInteger { Live, Baked };
inline NSString *const bake = @"bake", *const defaultValue = @"defaultValue";
inline NSString *const liveEdit = @"liveEdit", *const pinned = @"pinned";
inline NSString *const torn = @"torn", *const sheared = @"sheared", *const opening = @"openingArea";
inline NSString *const spring = @"springN", *const stop = @"stopN";
inline NSString *const controls = @"controls", *const key = @"key", *const value = @"value";
inline NSString *const options = @"options", *const unit = @"unit", *const coils = @"coils";
inline NSString *const min = @"min", *const max = @"max", *const error = @"error";
inline NSString *const hasPhysics = @"hasPhysics", *const mm = @"mm", *const ms = @"ms", *const peak = @"peakN";
}
