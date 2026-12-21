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

execute_process(
  COMMAND git rev-parse --short HEAD
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/.."
  OUTPUT_VARIABLE AGENT_POCKET_GIT_SHA
  OUTPUT_STRIP_TRAILING_WHITESPACE
  ERROR_QUIET
)
if(NOT AGENT_POCKET_GIT_SHA)
  set(AGENT_POCKET_GIT_SHA "dev")
endif()
get_filename_component(AGENT_POCKET_REPO_DIR "${CMAKE_CURRENT_SOURCE_DIR}/.." ABSOLUTE)
target_compile_definitions(agent-pocket PRIVATE
  AGENT_POCKET_VERSION="0.2.0"
  AGENT_POCKET_GIT_SHA="${AGENT_POCKET_GIT_SHA}"
  AGENT_POCKET_REPO_DIR="${AGENT_POCKET_REPO_DIR}"
)

if(APPLE)
  target_compile_options(agent-pocket PRIVATE -Wall -Wextra -Wno-unused-parameter)
endif()
