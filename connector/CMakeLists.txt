cmake_minimum_required(VERSION 3.16)
project(agent_pocket_connector LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# Option 1 (Fastest): Link against a prebuilt im_net_sdk directory
# containing include/ and lib/ (e.g. libim_net_sdk.dylib / im_net_sdk.lib / libim_net_sdk.a).
set(IM_NET_SDK_PREBUILT_DIR "$ENV{IM_NET_SDK_PREBUILT_DIR}"
    CACHE PATH "Path to prebuilt im_net_sdk directory (include/ + lib/)")

# Option 2 (Fallback): Build im_net_sdk from source directory.
set(_default_im_net_sdk_dir "")
if(DEFINED ENV{IM_NET_SDK_DIR} AND NOT "$ENV{IM_NET_SDK_DIR}" STREQUAL "")
  set(_default_im_net_sdk_dir "$ENV{IM_NET_SDK_DIR}")
elseif(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/../../Astro/sdks/im_net_sdk/CMakeLists.txt")
  get_filename_component(_default_im_net_sdk_dir
      "${CMAKE_CURRENT_SOURCE_DIR}/../../Astro/sdks/im_net_sdk" ABSOLUTE)
endif()
set(IM_NET_SDK_DIR "${_default_im_net_sdk_dir}"
    CACHE PATH "Path to Astro im_net_sdk source directory")

set(AGENT_POCKET_SDK_INCLUDES "")
set(AGENT_POCKET_SDK_RUNTIME_FILE "")

if(IM_NET_SDK_PREBUILT_DIR AND EXISTS "${IM_NET_SDK_PREBUILT_DIR}/include")
  message(STATUS "Using prebuilt im_net_sdk from: ${IM_NET_SDK_PREBUILT_DIR}")
  find_library(IM_NET_SDK_PREBUILT_LIB
    NAMES im_net_sdk libim_net_sdk
    PATHS
      "${IM_NET_SDK_PREBUILT_DIR}/lib"
      "${IM_NET_SDK_PREBUILT_DIR}/lib/release"
      "${IM_NET_SDK_PREBUILT_DIR}/lib/Release"
    NO_DEFAULT_PATH
    REQUIRED
  )
  add_library(im_net_sdk_prebuilt UNKNOWN IMPORTED)
  set_target_properties(im_net_sdk_prebuilt PROPERTIES
    IMPORTED_LOCATION "${IM_NET_SDK_PREBUILT_LIB}"
  )
  set(AGENT_POCKET_SDK_TARGET im_net_sdk_prebuilt)
  list(APPEND AGENT_POCKET_SDK_INCLUDES "${IM_NET_SDK_PREBUILT_DIR}/include")

  if(WIN32 AND EXISTS "${IM_NET_SDK_PREBUILT_DIR}/bin/im_net_sdk.dll")
    set(AGENT_POCKET_SDK_RUNTIME_FILE "${IM_NET_SDK_PREBUILT_DIR}/bin/im_net_sdk.dll")
  elseif(WIN32 AND EXISTS "${IM_NET_SDK_PREBUILT_DIR}/lib/im_net_sdk.dll")
    set(AGENT_POCKET_SDK_RUNTIME_FILE "${IM_NET_SDK_PREBUILT_DIR}/lib/im_net_sdk.dll")
  elseif(APPLE AND EXISTS "${IM_NET_SDK_PREBUILT_DIR}/lib/libim_net_sdk.dylib")
    set(AGENT_POCKET_SDK_RUNTIME_FILE "${IM_NET_SDK_PREBUILT_DIR}/lib/libim_net_sdk.dylib")
  elseif(UNIX AND EXISTS "${IM_NET_SDK_PREBUILT_DIR}/lib/libim_net_sdk.so")
    set(AGENT_POCKET_SDK_RUNTIME_FILE "${IM_NET_SDK_PREBUILT_DIR}/lib/libim_net_sdk.so")
  endif()
else()
  if(NOT IM_NET_SDK_DIR OR NOT EXISTS "${IM_NET_SDK_DIR}/CMakeLists.txt")
    message(FATAL_ERROR
      "im_net_sdk not found. Set -DIM_NET_SDK_PREBUILT_DIR=<prebuilt_dir> or "
      "-DIM_NET_SDK_DIR=<im_net_sdk_src_dir> (current IM_NET_SDK_DIR='${IM_NET_SDK_DIR}')")
  endif()

  # Build im_net_sdk into our build tree
  set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
  add_subdirectory("${IM_NET_SDK_DIR}" "${CMAKE_BINARY_DIR}/im_net_sdk" EXCLUDE_FROM_ALL)
  set(AGENT_POCKET_SDK_TARGET im_net_sdk)
  list(APPEND AGENT_POCKET_SDK_INCLUDES
    "${IM_NET_SDK_DIR}/include"
    "${CMAKE_BINARY_DIR}/im_net_sdk/generated/include"
  )
endif()

add_executable(agent-pocket
  src/main.cpp
  src/shell_util.cpp
  src/tools.cpp
  src/relay_client.cpp
  src/dispatcher.cpp
)

target_include_directories(agent-pocket PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}/src"
  ${AGENT_POCKET_SDK_INCLUDES}
)

target_link_libraries(agent-pocket PRIVATE ${AGENT_POCKET_SDK_TARGET})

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
  set_target_properties(agent-pocket PROPERTIES
    BUILD_RPATH "@executable_path;@executable_path/../lib;@executable_path/lib/release"
    INSTALL_RPATH "@executable_path;@executable_path/../lib"
  )
elseif(MSVC)
  target_compile_options(agent-pocket PRIVATE /utf-8 /W3)
  target_compile_definitions(agent-pocket PRIVATE _CRT_SECURE_NO_WARNINGS NOMINMAX WIN32_LEAN_AND_MEAN)
  target_link_libraries(agent-pocket PRIVATE ws2_32)
else()
  target_compile_options(agent-pocket PRIVATE -Wall -Wextra -Wno-unused-parameter)
  set_target_properties(agent-pocket PROPERTIES
    BUILD_RPATH "$ORIGIN;$ORIGIN/../lib;$ORIGIN/lib/release"
    INSTALL_RPATH "$ORIGIN;$ORIGIN/../lib"
  )
endif()

# Copy shared im_net_sdk runtime library next to agent-pocket for self-contained packaging
if(AGENT_POCKET_SDK_RUNTIME_FILE)
  add_custom_command(TARGET agent-pocket POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
      "${AGENT_POCKET_SDK_RUNTIME_FILE}"
      "$<TARGET_FILE_DIR:agent-pocket>"
    COMMENT "Copying prebuilt im_net_sdk runtime next to agent-pocket"
  )
elseif(TARGET im_net_sdk)
  get_target_property(_sdk_type im_net_sdk TYPE)
  if(_sdk_type STREQUAL "SHARED_LIBRARY")
    add_custom_command(TARGET agent-pocket POST_BUILD
      COMMAND ${CMAKE_COMMAND} -E copy_if_different
        "$<TARGET_FILE:im_net_sdk>"
        "$<TARGET_FILE_DIR:agent-pocket>"
      COMMENT "Copying built im_net_sdk shared library next to agent-pocket"
    )
  endif()
endif()
