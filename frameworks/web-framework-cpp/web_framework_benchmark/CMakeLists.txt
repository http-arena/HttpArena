cmake_minimum_required(VERSION 4.0.0)

set(CMAKE_CXX_STANDARD 23)

set(AS_DEPENDENCY ON)
set(WITH_PYTHON_EXECUTORS OFF)
set(WITH_DOTNET_EXECUTORS OFF)
set(BUILD_CC_API OFF)
set(BUILD_PYTHON_API OFF)
set(BUILD_CSHARP_API OFF)
set(DATABASE_URL "" CACHE STRING "")

set(WEB_FRAMEWORK_VERSION 3.5.2)

project(web_framework_benchmark)

include(FetchContent)

FetchContent_Declare(
	WebFramework
	GIT_REPOSITORY https://github.com/LazyPanda07/WebFramework.git
	GIT_TAG v${WEB_FRAMEWORK_VERSION}
)

FetchContent_MakeAvailable(WebFramework)

if (UNIX)
	add_definitions(-D__LINUX__)
endif()

if (NOT "${DATABASE_URL}" STREQUAL "")
	message("DATABASE_URL=${DATABASE_URL}")

	add_definitions(-DDATABASE_URL="${DATABASE_URL}")
endif()

add_subdirectory(server)
add_subdirectory(executors)

add_dependencies(
	server
	executors
)
