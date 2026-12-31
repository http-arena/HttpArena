cmake_minimum_required(VERSION 3.20)
project(httparena_bh_http LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# bh-http and its web-ext addon (gzip middleware + static-file handler) come
# from the pinned bh-http source tree built in the Dockerfile.
find_package(bh-http CONFIG REQUIRED)

add_executable(server main.cpp)
target_link_libraries(server PRIVATE bh::http bh::http-web-ext)

# Production Release build: IPO/LTO, with no benchmark-trained PGO.
include(CheckIPOSupported)
check_ipo_supported(RESULT BH_ENTRY_IPO_SUPPORTED OUTPUT BH_ENTRY_IPO_ERROR LANGUAGES CXX)
if(BH_ENTRY_IPO_SUPPORTED)
    set_property(TARGET server PROPERTY INTERPROCEDURAL_OPTIMIZATION_RELEASE TRUE)
elseif(NOT BH_ENTRY_IPO_SUPPORTED)
    message(STATUS "Entry IPO unavailable: ${BH_ENTRY_IPO_ERROR}")
endif()
