CXX ?= c++
BUILD ?= build
CXXFLAGS ?= -O3
COMMON := -std=c++20 -Wall -Wextra -Wpedantic -fPIC -MMD -MP -Iengine/include -Iengine/fluids -Iengine/metal
ENGINE_DIRS := engine/geometry engine/physics engine/materials engine/fluids engine/bindings
vpath %.cpp $(ENGINE_DIRS)
CORE := $(basename $(notdir $(filter-out engine/bindings/node.cpp,$(wildcard $(addsuffix /*.cpp,$(ENGINE_DIRS))))))
SUITES := $(patsubst tests/engine/%_test.cpp,%,$(filter-out %_metal_test.cpp,$(wildcard tests/engine/*_test.cpp)))
OBJECTS := $(addprefix $(BUILD)/,$(addsuffix .o,$(CORE)))
TESTS := $(addprefix $(BUILD)/,$(addsuffix _test,$(SUITES)))
REPLAY := tests/engine/data/light-ram-0.19.0.csv
JOLT_ROOT := $(BUILD)/deps/JoltPhysics-5.3.0
# Match Forge's C++ exception ABI in both the adapter and Jolt. Disabling
# RTTI in just one archive breaks standard exception catches on macOS.
JOLT_FLAGS := -isystem $(JOLT_ROOT) -DNDEBUG -pthread
JOLT_LIB := $(BUILD)/libJolt.a
LIBRARIES := $(BUILD)/libcad.a $(JOLT_LIB)
NODE_MODULES := node_modules
NODE_FLAGS := -isystem $(NODE_MODULES)/node-api-headers/include -isystem $(NODE_MODULES)/node-addon-api
NODE_LINK := -shared
ifeq ($(shell uname),Darwin)
NODE_LINK := -bundle -undefined dynamic_lookup
OBJECTS += $(patsubst engine/metal/%.mm,$(BUILD)/%.o,$(wildcard engine/metal/*_metal.mm))
TESTS += $(patsubst tests/engine/%.cpp,$(BUILD)/%,$(wildcard tests/engine/*_metal_test.cpp))
AIR_LIBS := -framework Foundation -framework Metal
endif

.PHONY: all test bench addon
all: $(LIBRARIES)
test: $(TESTS)
	set -e; for suite in $(TESTS); do \
		if [ "$$suite" = "$(BUILD)/physics_test" ]; then "$$suite" $(REPLAY); else "$$suite"; fi; \
	done
bench: $(BUILD)/benchmark
	@$(BUILD)/benchmark
addon: $(BUILD)/cad.node

$(BUILD):
	mkdir -p $@
# The dependency is immutable once verified. Read its source list in a
# sub-make after extraction, sharing the caller's parallel job limit.
$(JOLT_ROOT)/.verified: engine/fetch-jolt.sh | $(BUILD)
	sh engine/fetch-jolt.sh "$(BUILD)/deps"
$(JOLT_LIB): $(JOLT_ROOT)/.verified Makefile
	$(MAKE) jolt-archive
ifeq ($(MAKECMDGOALS),jolt-archive)
JOLT_SOURCES := $(shell find $(JOLT_ROOT)/Jolt -name '*.cpp' | LC_ALL=C sort)
JOLT_OBJECTS := $(patsubst $(JOLT_ROOT)/Jolt/%.cpp,$(BUILD)/jolt/%.o,$(JOLT_SOURCES))
.PHONY: jolt-archive
jolt-archive: $(JOLT_OBJECTS)
	$(AR) rcs $(JOLT_LIB) $^
$(BUILD)/jolt/%.o: $(JOLT_ROOT)/Jolt/%.cpp $(JOLT_ROOT)/.verified Makefile
	@mkdir -p $(@D)
	$(CXX) -std=c++20 -fPIC -O3 $(JOLT_FLAGS) -c $< -o $@
endif
$(BUILD)/mechanism.o: engine/physics/mechanism.cpp $(JOLT_ROOT)/.verified Makefile | $(BUILD)
	$(CXX) $(COMMON) $(CXXFLAGS) $(JOLT_FLAGS) -c $< -o $@
$(BUILD)/%_metal.o: engine/metal/%_metal.mm | $(BUILD)
	$(CXX) $(COMMON) $(CXXFLAGS) -fobjc-arc -c $< -o $@
$(BUILD)/%.o: %.cpp | $(BUILD)
	$(CXX) $(COMMON) $(CXXFLAGS) -c $< -o $@
$(BUILD)/libcad.a: $(OBJECTS)
	$(AR) rcs $@ $^
$(BUILD)/%_test: tests/engine/%_test.cpp $(LIBRARIES)
	$(CXX) $(COMMON) $(CXXFLAGS) $(filter %.cpp %.a,$^) $(AIR_LIBS) -pthread -o $@
$(BUILD)/benchmark: benchmarks/benchmark.cpp $(LIBRARIES)
	$(CXX) $(COMMON) $(CXXFLAGS) $(filter %.cpp %.a,$^) $(AIR_LIBS) -pthread -o $@
$(BUILD)/cad.node: engine/bindings/node.cpp $(LIBRARIES)
	$(CXX) $(COMMON) $(CXXFLAGS) $(NODE_FLAGS) $(NODE_LINK) $(filter %.cpp %.a,$^) $(AIR_LIBS) -pthread -o $@

-include $(wildcard $(BUILD)/*.d)

# Optional macOS viewer. The app stays beside the source so designs can
# import the same TypeScript API and rebuilt addon as the test suite.
ifeq ($(shell uname),Darwin)
APP := Forge.app
CONTENTS := $(APP)/Contents
NODE ?= $(shell command -v node)
MOTION_LIBS := -framework Cocoa -framework QuartzCore -framework AVFAudio -framework Accelerate
VIEWER_OBJECTS := $(patsubst desktop/%.mm,$(BUILD)/viewer_%.o,$(wildcard desktop/*.mm))
VIEWER_LIBS := $(MOTION_LIBS) -framework Metal -framework MetalKit -framework UniformTypeIdentifiers
DESKTOP_FLAGS := $(COMMON) -Idesktop -Iengine/acoustics -Iengine/bindings
VIEWER_FLAGS := $(filter-out -Wpedantic,$(DESKTOP_FLAGS)) -fobjc-arc

.PHONY: viewer camera-test viewer-test
viewer: addon $(BUILD)/Forge
	test -x "$(NODE)"
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	cp $(BUILD)/Forge "$(CONTENTS)/MacOS/"
	cp desktop/Info.plist "$(CONTENTS)/"
	cp desktop/Viewport.metal "$(CONTENTS)/Resources/"
	cp $(JOLT_ROOT)/LICENSE "$(CONTENTS)/Resources/Jolt-LICENSE.txt"
	cp THIRD_PARTY.md "$(CONTENTS)/Resources/"
	cp docs/media/engine-spectrogram.png "$(CONTENTS)/Resources/"
	printf '%s\n' "$(NODE)" > "$(CONTENTS)/Resources/node-path"
	codesign --force --sign - "$(APP)"
$(BUILD)/viewer_%Test.o: tests/desktop/%Test.mm | $(BUILD)
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) -c $< -o $@
$(BUILD)/viewer_%.o: desktop/%.mm | $(BUILD)
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) -c $< -o $@
$(BUILD)/Forge: $(VIEWER_OBJECTS) $(LIBRARIES)
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) $^ $(VIEWER_LIBS) -o $@
camera-test: $(BUILD)/camera_test
	$(BUILD)/camera_test
viewer-test: camera-test $(BUILD)/scalar_slice_test $(BUILD)/study_player_test $(BUILD)/slice_panel_test $(BUILD)/project_tree_test $(BUILD)/mechanism_tape_test $(BUILD)/command_search_test $(BUILD)/command_palette_test
	$(BUILD)/study_player_test
	$(BUILD)/scalar_slice_test
	$(BUILD)/slice_panel_test
	$(BUILD)/project_tree_test
	$(BUILD)/mechanism_tape_test
	$(BUILD)/command_search_test
	$(BUILD)/command_palette_test
$(BUILD)/slice_panel_test: $(BUILD)/viewer_SlicePanelTest.o $(BUILD)/viewer_SlicePanel.o
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) $^ $(MOTION_LIBS) -o $@
$(BUILD)/command_search_test: $(BUILD)/viewer_CommandSearchTest.o
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) $^ -framework Foundation -o $@
$(BUILD)/command_palette_test: $(BUILD)/viewer_CommandPaletteTest.o $(BUILD)/viewer_CommandPalette.o
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) $^ -framework Cocoa -framework QuartzCore -o $@
$(BUILD)/mechanism_tape_test: tests/desktop/MechanismTapeTest.cpp desktop/MechanismTape.hpp desktop/GasMicrophone.hpp | $(BUILD)
	$(CXX) $(DESKTOP_FLAGS) $(CXXFLAGS) $< -o $@
$(BUILD)/project_tree_test: $(BUILD)/viewer_ProjectTreeTest.o $(BUILD)/viewer_ProjectTree.o
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) $^ -framework Cocoa -o $@
$(BUILD)/study_player_test: $(BUILD)/viewer_StudyPlayerTest.o $(BUILD)/viewer_StudyPlayer.o $(BUILD)/viewer_PlaybackRuler.o $(BUILD)/viewer_PlaybackWidgets.o $(BUILD)/viewer_RunDetails.o $(BUILD)/viewer_RatePicker.o $(BUILD)/viewer_SpectrumView.o
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) $^ $(MOTION_LIBS) -o $@
$(BUILD)/scalar_slice_test: tests/desktop/ScalarSliceTest.cpp desktop/ScalarSlice.hpp | $(BUILD)
	$(CXX) $(DESKTOP_FLAGS) $(CXXFLAGS) $< -o $@
$(BUILD)/camera_test: tests/desktop/CameraTest.cpp desktop/Camera.hpp | $(BUILD)
	$(CXX) $(DESKTOP_FLAGS) $(CXXFLAGS) $< -o $@
endif
