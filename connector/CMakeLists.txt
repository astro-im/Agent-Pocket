cmake_minimum_required(VERSION 3.16)
project(agent_pocket_connector LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(IM_NET_SDK_DIR "/Users/dylan/workspace/Astro/sdks/im_net_sdk"
    CACHE PATH "Path to Astro im_net_sdk source directory")

if(NOT EXISTS "${IM_NET_SDK_DIR}/CMakeLists.txt")
  message(FATAL_ERROR "im_net_sdk not found at IM_NET_SDK_DIR=${IM_NET_SDK_DIR}")
endif()

# Build im_net_sdk as a static library into our build tree
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
add_subdirectory("${IM_NET_SDK_DIR}" "${CMAKE_BINARY_DIR}/im_net_sdk" EXCLUDE_FROM_ALL)

add_executable(agent-pocket
  src/main.cpp
  src/shell_util.cpp
  src/tools.cpp
  src/relay_client.cpp
  src/dispatcher.cpp
)

target_include_directories(agent-pocket PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}/src"
  "${IM_NET_SDK_DIR}/include"
  "${CMAKE_BINARY_DIR}/im_net_sdk/generated/include"
)

target_link_libraries(agent-pocket PRIVATE im_net_sdk)

if(APPLE)
  target_compile_options(agent-pocket PRIVATE -Wall -Wextra -Wno-unused-parameter)
endif()
