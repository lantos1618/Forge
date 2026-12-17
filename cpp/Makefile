CXX ?= c++
BUILD ?= build
CXXFLAGS ?= -O3
COMMON := -std=c++20 -Wall -Wextra -Wpedantic -fPIC -MMD -MP -Iinclude
CORE := geom assembly resolver_lm physics_xpbd mechanism fea_tet4 optimize scene_ir ffi
SUITES := geom assembly resolver physics mechanism fea optimize ffi
OBJECTS := $(addprefix $(BUILD)/,$(addsuffix .o,$(CORE)))
TESTS := $(addprefix $(BUILD)/,$(addsuffix _test,$(SUITES)))
REPLAY := tests/data/light-ram-0.19.0.csv
NODE_MODULES := ../ts/node_modules
NODE_FLAGS := -isystem $(NODE_MODULES)/node-api-headers/include -isystem $(NODE_MODULES)/node-addon-api
NODE_LINK := -shared
ifeq ($(shell uname),Darwin)
NODE_LINK := -bundle -undefined dynamic_lookup
endif

.PHONY: all test bench addon
all: $(BUILD)/libcad.a
test: $(TESTS)
	set -e; for suite in $(TESTS); do \
		if [ "$$suite" = "$(BUILD)/physics_test" ]; then "$$suite" $(REPLAY); else "$$suite"; fi; \
	done
bench: $(BUILD)/benchmark
	@$(BUILD)/benchmark
addon: $(BUILD)/cad.node

$(BUILD):
	mkdir -p $@
$(BUILD)/%.o: src/%.cpp | $(BUILD)
	$(CXX) $(COMMON) $(CXXFLAGS) -c $< -o $@
$(BUILD)/libcad.a: $(OBJECTS)
	$(AR) rcs $@ $^
$(BUILD)/%_test: tests/%_test.cpp $(BUILD)/libcad.a
	$(CXX) $(COMMON) $(CXXFLAGS) $(filter %.cpp %.a,$^) -o $@
$(BUILD)/benchmark: bench/benchmark.cpp $(BUILD)/libcad.a
	$(CXX) $(COMMON) $(CXXFLAGS) $(filter %.cpp %.a,$^) -o $@
$(BUILD)/cad.node: src/node.cpp $(BUILD)/libcad.a
	$(CXX) $(COMMON) $(CXXFLAGS) $(NODE_FLAGS) $(NODE_LINK) $(filter %.cpp %.a,$^) -o $@

-include $(wildcard $(BUILD)/*.d)

# Optional macOS viewer. The app stays beside the source so designs can
# import the same TypeScript API and rebuilt addon as the test suite.
ifeq ($(shell uname),Darwin)
APP := ../Forge.app
CONTENTS := $(APP)/Contents
NODE ?= $(shell command -v node)
VIEWER_OBJECTS := $(addprefix $(BUILD)/viewer_,App.o Viewport.o ModelSession.o AssemblyTree.o MotionBar.o SourceEditor.o Interaction.o)
VIEWER_LIBS := -framework Cocoa -framework Metal -framework MetalKit -framework QuartzCore -framework UniformTypeIdentifiers
VIEWER_FLAGS := -std=c++20 -Wall -Wextra -fobjc-arc -MMD -MP -Iinclude

.PHONY: viewer camera-test viewer-test
viewer: addon $(BUILD)/Forge
	test -x "$(NODE)"
	mkdir -p "$(CONTENTS)/MacOS" "$(CONTENTS)/Resources"
	cp $(BUILD)/Forge "$(CONTENTS)/MacOS/"
	cp viewer/Info.plist "$(CONTENTS)/"
	cp viewer/Viewport.metal "$(CONTENTS)/Resources/"
	printf '%s\n' "$(NODE)" > "$(CONTENTS)/Resources/node-path"
	codesign --force --sign - "$(APP)"
$(BUILD)/viewer_%.o: viewer/%.mm | $(BUILD)
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) -c $< -o $@
$(BUILD)/Forge: $(VIEWER_OBJECTS) $(BUILD)/libcad.a
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) $^ $(VIEWER_LIBS) -o $@
camera-test: $(BUILD)/camera_test
	$(BUILD)/camera_test
viewer-test: camera-test $(BUILD)/motion_bar_test
	$(BUILD)/motion_bar_test
$(BUILD)/motion_bar_test: $(BUILD)/viewer_MotionBarTest.o $(BUILD)/viewer_MotionBar.o
	$(CXX) $(VIEWER_FLAGS) $(CXXFLAGS) $^ -framework Cocoa -framework QuartzCore -o $@
$(BUILD)/camera_test: viewer/CameraTest.cpp viewer/Camera.hpp | $(BUILD)
	$(CXX) $(COMMON) $(CXXFLAGS) $< -o $@
endif
