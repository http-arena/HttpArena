cmake_minimum_required(VERSION 3.24)
project(httparena_bh_http LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# bh-http and its web-ext addon (gzip middleware + static-file handler) come
# from the pinned bh-http source tree built in the Dockerfile.
find_package(bh-http CONFIG REQUIRED)
find_package(mimalloc CONFIG REQUIRED)

add_executable(server main.cpp)
target_link_libraries(server PRIVATE bh::http bh::http-web-ext
    "$<LINK_LIBRARY:WHOLE_ARCHIVE,mimalloc-static>")
# Export the standard allocation entry points so dynamically linked libraries
# can resolve them to the same allocator; keep its default production options.
target_link_options(server PRIVATE
    "-Wl,--export-dynamic-symbol=malloc"
    "-Wl,--export-dynamic-symbol=free"
    "-Wl,--export-dynamic-symbol=calloc"
    "-Wl,--export-dynamic-symbol=realloc"
    "-Wl,--export-dynamic-symbol=_Znwm"
    "-Wl,--export-dynamic-symbol=_ZdlPv")

# Production Release build: IPO/LTO, with no benchmark-trained PGO.
include(CheckIPOSupported)
check_ipo_supported(RESULT BH_ENTRY_IPO_SUPPORTED OUTPUT BH_ENTRY_IPO_ERROR LANGUAGES CXX)
if(BH_ENTRY_IPO_SUPPORTED)
    set_property(TARGET server PROPERTY INTERPROCEDURAL_OPTIMIZATION_RELEASE TRUE)
elseif(NOT BH_ENTRY_IPO_SUPPORTED)
    message(STATUS "Entry IPO unavailable: ${BH_ENTRY_IPO_ERROR}")
endif()
