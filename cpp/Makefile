CXX ?= c++
BUILD ?= build
CXXFLAGS ?= -O3
COMMON := -std=c++20 -Wall -Wextra -Wpedantic -fPIC -MMD -MP -Iinclude
CORE := geom assembly resolver_lm physics_xpbd fea_tet4 optimize scene_ir ffi
SUITES := geom assembly resolver physics fea optimize ffi
OBJECTS := $(addprefix $(BUILD)/,$(addsuffix .o,$(CORE)))
TESTS := $(addprefix $(BUILD)/,$(addsuffix _test,$(SUITES)))
REPLAY := ../Handoff/light-ram-0.19.0.csv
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
