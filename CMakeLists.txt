cmake_minimum_required(VERSION 3.20)
project(ForgeCAD LANGUAGES CXX)

# Exercise the scalar fallback on Apple development machines as well.
option(FORGE_PORTABLE_CPU "Use CPU solvers without Metal, Apple Dispatch or ARM NEON" OFF)
option(FORGE_NODE_ADDON "Build the Node-API module after npm ci" OFF)
if(MSVC)
    add_compile_options(/utf-8 /Zc:__cplusplus)
endif()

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
set_source_files_properties(engine/physics/mechanism.cpp PROPERTIES
    COMPILE_DEFINITIONS NDEBUG
    INCLUDE_DIRECTORIES "${jolt_SOURCE_DIR}")

file(GLOB ENGINE_SOURCES CONFIGURE_DEPENDS
    engine/geometry/*.cpp engine/physics/*.cpp engine/materials/*.cpp
    engine/fluids/*.cpp engine/bindings/*.cpp)
# Keep the Node-API entry point out of the standalone library.
list(REMOVE_ITEM ENGINE_SOURCES "${CMAKE_CURRENT_SOURCE_DIR}/engine/bindings/node.cpp")
add_library(cad STATIC ${ENGINE_SOURCES})
target_include_directories(cad PUBLIC engine/include PRIVATE engine/fluids engine/metal)
target_link_libraries(cad PRIVATE forge_jolt)
if(FORGE_PORTABLE_CPU)
    target_compile_definitions(cad PUBLIC FORGE_PORTABLE_CPU=1)
elseif(APPLE)
    enable_language(OBJCXX)
    file(GLOB METAL_SOURCES CONFIGURE_DEPENDS engine/metal/*_metal.mm)
    target_sources(cad PRIVATE ${METAL_SOURCES})
    set_target_properties(cad PROPERTIES OBJCXX_STANDARD 20 OBJCXX_STANDARD_REQUIRED ON)
    set_source_files_properties(${METAL_SOURCES} PROPERTIES COMPILE_OPTIONS "-fobjc-arc")
    target_link_libraries(cad PRIVATE "-framework Metal" "-framework Foundation")
endif()
target_compile_features(cad PUBLIC cxx_std_20)
set_target_properties(cad PROPERTIES CXX_EXTENSIONS OFF POSITION_INDEPENDENT_CODE ON)
add_executable(benchmark benchmarks/benchmark.cpp)
target_link_libraries(benchmark PRIVATE cad)

if(FORGE_NODE_ADDON)
    set(NAPI "${CMAKE_CURRENT_SOURCE_DIR}/node_modules/node-api-headers")
    set(NODE_ADDON_API "${CMAKE_CURRENT_SOURCE_DIR}/node_modules/node-addon-api")
    if(NOT EXISTS "${NAPI}/include/node_api.h" OR NOT EXISTS "${NODE_ADDON_API}/napi.h")
        message(FATAL_ERROR "Run npm ci at the Forge root before enabling FORGE_NODE_ADDON")
    endif()
    add_library(forge_node MODULE engine/bindings/node.cpp)
    target_link_libraries(forge_node PRIVATE cad)
    target_include_directories(forge_node SYSTEM PRIVATE "${NAPI}/include" "${NODE_ADDON_API}")
    target_compile_definitions(forge_node PRIVATE BUILDING_NODE_EXTENSION)
    # Keep the SDK path stable with multi-configuration generators as well.
    set_target_properties(forge_node PROPERTIES PREFIX "" OUTPUT_NAME cad SUFFIX ".node"
        LIBRARY_OUTPUT_DIRECTORY "$<1:${CMAKE_CURRENT_BINARY_DIR}>")
    if(APPLE)
        target_link_options(forge_node PRIVATE "LINKER:-undefined,dynamic_lookup")
    elseif(MSVC)
        # The addon exports napi_register_module_v1. Keep its import
        # library separate from the static cad.lib it links against.
        set_target_properties(forge_node PROPERTIES ARCHIVE_OUTPUT_NAME forge_node)
        # node-api-headers ships the export list for node.exe. Match the
        # import library to the target compiler, including cross builds.
        set(node_def "${NAPI}/def/node_api.def")
        set(node_lib "${CMAKE_CURRENT_BINARY_DIR}/forge_node_api.lib")
        add_custom_command(OUTPUT "${node_lib}"
            COMMAND "${CMAKE_AR}" /NOLOGO "/DEF:${node_def}"
                    "/MACHINE:${CMAKE_CXX_COMPILER_ARCHITECTURE_ID}" "/OUT:${node_lib}"
            DEPENDS "${node_def}" VERBATIM)
        add_custom_target(forge_node_imports DEPENDS "${node_lib}")
        add_dependencies(forge_node forge_node_imports)
        target_link_libraries(forge_node PRIVATE "${node_lib}")
    endif()
endif()

include(CTest)
if(BUILD_TESTING)
    file(GLOB ENGINE_TESTS CONFIGURE_DEPENDS tests/engine/*_test.cpp)
    foreach(source IN LISTS ENGINE_TESTS)
        get_filename_component(test_name "${source}" NAME_WE)
        string(REGEX REPLACE "_test$" "" suite "${test_name}")
        if((NOT APPLE OR FORGE_PORTABLE_CPU) AND suite MATCHES "_metal$")
            continue()
        endif()
        add_executable(${suite}_test "${source}")
        target_link_libraries(${suite}_test PRIVATE cad)
        if(suite STREQUAL "physics")
            add_test(NAME physics COMMAND physics_test "${CMAKE_CURRENT_SOURCE_DIR}/tests/engine/data/light-ram-0.19.0.csv")
        else()
            add_test(NAME ${suite} COMMAND ${suite}_test)
        endif()
    endforeach()
endif()
