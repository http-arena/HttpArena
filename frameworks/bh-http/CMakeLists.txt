cmake_minimum_required(VERSION 3.20)
project(httparena_bh_http LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# bh-http and its web-ext addon (gzip middleware + static-file handler) come
# from vcpkg: see vcpkg.json and the overlay ports in the Dockerfile.
find_package(bh-http CONFIG REQUIRED)

add_executable(server main.cpp)
target_link_libraries(server PRIVATE bh::http bh::http-web-ext)

# Apply the tuned framework's ISA baseline to the application translation unit
# as well. Keep the standard entry portable, and do not use -march=native.
if(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang" AND
   CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|amd64|AMD64)$")
    target_compile_options(server PRIVATE $<$<CONFIG:Release>:-march=x86-64-v3>)
endif()

include(CheckIPOSupported)
check_ipo_supported(RESULT BH_ENTRY_IPO_SUPPORTED OUTPUT BH_ENTRY_IPO_ERROR LANGUAGES CXX)
if(BH_ENTRY_IPO_SUPPORTED)
    set_property(TARGET server PROPERTY INTERPROCEDURAL_OPTIMIZATION_RELEASE TRUE)
else()
    message(STATUS "Entry IPO unavailable: ${BH_ENTRY_IPO_ERROR}")
endif()
