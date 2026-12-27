cmake_minimum_required(VERSION 3.20 FATAL_ERROR)
project(httparena_beast_baseline LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(Boost CONFIG REQUIRED COMPONENTS headers)
find_package(Threads REQUIRED)

add_executable(server main.cxx)
target_link_libraries(server PRIVATE Boost::headers Threads::Threads)
