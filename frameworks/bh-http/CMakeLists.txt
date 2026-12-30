cmake_minimum_required(VERSION 3.20)
project(httparena_bh_http LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# bh-http and its web-ext addon (gzip middleware + static-file handler) come
# from the pinned bh-http source tree built in the Dockerfile.
find_package(bh-http CONFIG REQUIRED)

add_executable(server main.cpp)
target_link_libraries(server PRIVATE bh::http bh::http-web-ext)

# Apply the tuned framework's ISA baseline to the application translation unit
# as well. Keep the standard entry portable, and do not use -march=native.
if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang" AND
   CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|amd64|AMD64)$")
    target_compile_options(server PRIVATE $<$<CONFIG:Release>:-march=x86-64-v3>)
endif()

# Two-stage PGO: the Dockerfile builds an instrumented binary with
# -DBH_ENTRY_PGO_GENERATE=ON, runs pgo_train.py against it, then rebuilds with
# -DBH_ENTRY_PGO_PROFILE_DIR=<dir>.  Without a profile (plain local builds) this
# falls back to the previous LTO-only build.
option(BH_ENTRY_PGO_GENERATE "Build an instrumented binary for PGO training" OFF)
set(BH_ENTRY_PGO_PROFILE_DIR "" CACHE PATH "Directory containing GCC PGO .gcda files")
if(CMAKE_CXX_COMPILER_ID STREQUAL "GNU")
    if(BH_ENTRY_PGO_GENERATE)
        if(NOT BH_ENTRY_PGO_PROFILE_DIR)
            message(FATAL_ERROR "BH_ENTRY_PGO_GENERATE requires BH_ENTRY_PGO_PROFILE_DIR")
        endif()
        target_compile_options(server PRIVATE
            $<$<CONFIG:Release>:-fprofile-generate=${BH_ENTRY_PGO_PROFILE_DIR}>)
        target_link_options(server PRIVATE
            $<$<CONFIG:Release>:-fprofile-generate=${BH_ENTRY_PGO_PROFILE_DIR}>)
        message(STATUS "Entry PGO: instrumentation enabled (${BH_ENTRY_PGO_PROFILE_DIR})")
    elseif(BH_ENTRY_PGO_PROFILE_DIR AND IS_DIRECTORY "${BH_ENTRY_PGO_PROFILE_DIR}")
        file(GLOB_RECURSE _bh_entry_pgo_files "${BH_ENTRY_PGO_PROFILE_DIR}/*.gcda")
        if(_bh_entry_pgo_files)
            target_compile_options(server PRIVATE
                $<$<CONFIG:Release>:-fprofile-use=${BH_ENTRY_PGO_PROFILE_DIR}>
                $<$<CONFIG:Release>:-fprofile-correction>)
            target_link_options(server PRIVATE
                $<$<CONFIG:Release>:-fprofile-use=${BH_ENTRY_PGO_PROFILE_DIR}>)
            message(STATUS "Entry PGO: using profile ${BH_ENTRY_PGO_PROFILE_DIR}")
        else()
            message(STATUS "Entry PGO: no .gcda in ${BH_ENTRY_PGO_PROFILE_DIR}; building without PGO")
        endif()
    endif()
endif()

include(CheckIPOSupported)
check_ipo_supported(RESULT BH_ENTRY_IPO_SUPPORTED OUTPUT BH_ENTRY_IPO_ERROR LANGUAGES CXX)
if(BH_ENTRY_IPO_SUPPORTED AND NOT BH_ENTRY_PGO_GENERATE)
    set_property(TARGET server PROPERTY INTERPROCEDURAL_OPTIMIZATION_RELEASE TRUE)
elseif(NOT BH_ENTRY_IPO_SUPPORTED)
    message(STATUS "Entry IPO unavailable: ${BH_ENTRY_IPO_ERROR}")
endif()
