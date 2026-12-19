# macOS, from the repository root after installing ts dependencies.
# make -s -C cpp -f bench/wave_viewer.mk wave-viewer CHOICES="0 1 2 3" BACKEND=2
# CHOICES=all sweeps every axialCells index in 10-detonation-wave.ts.
# BACKEND is 0 Auto, 1 CPU or 2 Metal. NODE accepts a full Node binary path.
# BEAM is 0 unobstructed, 1 flexible (default) or 2 rigid.
# Reuses one viewer and one worker. Each grid warms up, resets, then plays
# at 1× from t=0 until Metal finishes drawing t=2.2. One JSON row per grid.
# Render FPS counts completed Metal draws, including any occluded frames.
# Presentations only counts frames confirmed on screen by that point.
# Simulation FPS counts solved output steps. The minimum rate is over
# rolling 10-output windows between Live worker replies, including startup.
include Makefile

BENCH_ROOT := $(BUILD)/wave_viewer
BENCH_APP := $(BENCH_ROOT)/WaveViewer.app/Contents
BENCH_BIN := $(BENCH_APP)/MacOS/WaveViewer
CHOICES ?= 0
BACKEND ?= 0
BEAM ?= 1
.PHONY: wave-viewer
wave-viewer: addon $(BENCH_BIN)
	@test -x "$(NODE)"
	@mkdir -p "$(BENCH_APP)/Resources"
	@ln -sfn "$(abspath ../ts)" "$(BENCH_ROOT)/ts"
	@cp viewer/Viewport.metal "$(BENCH_APP)/Resources/"
	@printf '%s\n' "$(NODE)" > "$(BENCH_APP)/Resources/node-path"
	@sed -e s/Forge/WaveViewer/g -e s/dev.forge.cad/dev.forge.waveviewer/ viewer/Info.plist > "$(BENCH_APP)/Info.plist"
	@"$(BENCH_BIN)" "$(BACKEND)" "$(BEAM)" $(CHOICES)

$(BENCH_BIN): $(BUILD)/wave_viewer.o $(filter-out $(BUILD)/viewer_App.o,$(VIEWER_OBJECTS)) $(LIBRARIES)
	@mkdir -p "$(@D)"
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) $^ $(VIEWER_LIBS) -o $@
$(BUILD)/wave_viewer.o: bench/wave_viewer.mm bench/wave_viewer.mk | $(BUILD)
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) -Iviewer -c $< -o $@
