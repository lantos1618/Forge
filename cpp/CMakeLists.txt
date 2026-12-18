cmake_minimum_required(VERSION 3.20)
project(ForgeCAD LANGUAGES CXX)

# Use the same pinned source as Make. Reuse the verified download when
# both build systems share a checkout, including when working offline.
include(FetchContent)
if(POLICY CMP0135)
    cmake_policy(SET CMP0135 NEW)
endif()
set(JOLT_VERSION 5.3.0)
set(JOLT_ARCHIVE "${CMAKE_CURRENT_SOURCE_DIR}/build/deps/JoltPhysics-v${JOLT_VERSION}.tar.gz")
if(NOT EXISTS "${JOLT_ARCHIVE}")
    set(JOLT_ARCHIVE "https://codeload.github.com/jrouwe/JoltPhysics/tar.gz/refs/tags/v${JOLT_VERSION}")
endif()
FetchContent_Declare(jolt
    URL "${JOLT_ARCHIVE}"
    URL_HASH SHA256=e7f9621e480646c434150e1fbe3a9410f4ec4b04ffe54791e0678326b741b918
    TLS_VERIFY ON)
FetchContent_MakeAvailable(jolt)
find_package(Threads REQUIRED)
file(GLOB_RECURSE JOLT_SOURCES "${jolt_SOURCE_DIR}/Jolt/*.cpp")
add_library(forge_jolt STATIC ${JOLT_SOURCES})
set_target_properties(forge_jolt PROPERTIES CXX_EXTENSIONS OFF POSITION_INDEPENDENT_CODE ON)
target_compile_features(forge_jolt PRIVATE cxx_std_20)
target_link_libraries(forge_jolt PUBLIC Threads::Threads)
target_compile_definitions(forge_jolt PRIVATE NDEBUG)
target_include_directories(forge_jolt PRIVATE "${jolt_SOURCE_DIR}")
set_source_files_properties(src/mechanism.cpp PROPERTIES
    COMPILE_DEFINITIONS NDEBUG
    INCLUDE_DIRECTORIES "${jolt_SOURCE_DIR}")

add_library(cad STATIC
    src/geom.cpp src/assembly.cpp src/resolver_lm.cpp src/physics_xpbd.cpp src/mechanism.cpp
    src/fea_tet4.cpp src/optimize.cpp src/scene_ir.cpp src/ffi.cpp)
target_include_directories(cad PUBLIC include)
target_link_libraries(cad PRIVATE forge_jolt)
if(APPLE)
    enable_language(OBJCXX)
    target_sources(cad PRIVATE src/air_metal.mm)
    set_target_properties(cad PROPERTIES OBJCXX_STANDARD 20 OBJCXX_STANDARD_REQUIRED ON)
    set_source_files_properties(src/air_metal.mm PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
    target_link_libraries(cad PRIVATE "-framework Metal" "-framework Foundation")
endif()
target_compile_features(cad PUBLIC cxx_std_20)
set_target_properties(cad PROPERTIES CXX_EXTENSIONS OFF POSITION_INDEPENDENT_CODE ON)
add_executable(benchmark bench/benchmark.cpp)
target_link_libraries(benchmark PRIVATE cad)

include(CTest)
if(BUILD_TESTING)
    foreach(suite geom assembly resolver physics mechanism coil qev air wave fea optimize ffi)
        add_executable(${suite}_test tests/${suite}_test.cpp)
        target_link_libraries(${suite}_test PRIVATE cad)
        if(suite STREQUAL "physics")
            add_test(NAME physics COMMAND physics_test "${CMAKE_CURRENT_SOURCE_DIR}/tests/data/light-ram-0.19.0.csv")
        else()
            add_test(NAME ${suite} COMMAND ${suite}_test)
        endif()
    endforeach()
endif()
