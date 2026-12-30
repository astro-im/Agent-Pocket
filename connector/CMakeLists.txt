cmake_minimum_required(VERSION 3.16)
if(APPLE AND NOT DEFINED CMAKE_OSX_DEPLOYMENT_TARGET AND "$ENV{MACOSX_DEPLOYMENT_TARGET}" STREQUAL "")
  set(CMAKE_OSX_DEPLOYMENT_TARGET "12.0" CACHE STRING "Minimum macOS deployment version")
endif()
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
  elseif(WIN32 AND EXISTS "${IM_NET_SDK_PREBUILT_DIR}/lib/libim_net_sdk.dll")
    set(AGENT_POCKET_SDK_RUNTIME_FILE "${IM_NET_SDK_PREBUILT_DIR}/lib/libim_net_sdk.dll")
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

find_package(SQLite3 REQUIRED)

add_executable(agent-pocket
  src/main.cpp
  src/shell_util.cpp
  src/tools.cpp
  src/relay_client.cpp
  src/relay_client_media.cpp
  src/dispatcher.cpp
  src/application/attachment_resolver.cpp
  src/application/dispatcher_payloads.cpp
  src/application/dispatcher_turns.cpp
  src/application/dispatcher_commands.cpp
  src/application/dispatcher_lifecycle.cpp
  src/application/engine_registry.cpp
  src/infrastructure/os/autostart_service.cpp
  src/infrastructure/os/daemon_manager.cpp
  src/infrastructure/os/engine_helpers.cpp
  src/infrastructure/os/image_preview_util.cpp
  src/infrastructure/os/remote_fs_service.cpp
  src/infrastructure/os/sleep_inhibitor.cpp
  src/interfaces/selftest_command.cpp
  src/infrastructure/qr/qr_encoder.cpp
  src/infrastructure/qr/pairing_qr.cpp
  src/infrastructure/storage/jsonl_mirror_store.cpp
  src/infrastructure/storage/json_sqlite_helpers.cpp
  src/infrastructure/storage/session_config_store.cpp
  src/infrastructure/engines/stream_cli_engine_base.cpp
  src/infrastructure/engines/antigravity_engine.cpp
  src/infrastructure/engines/antigravity_project_store.cpp
  src/infrastructure/engines/antigravity_project_rpc.cpp
  src/infrastructure/engines/codex_engine.cpp
  src/infrastructure/engines/codex_model_resolver.cpp
  src/infrastructure/engines/codex_project_sync.cpp
  src/infrastructure/engines/dsh_engine.cpp
  src/infrastructure/engines/dsh_approval_helpers.cpp
  src/infrastructure/engines/cursor_engine.cpp
  src/infrastructure/engines/grok_daemon_client.cpp
  src/infrastructure/engines/grok_daemon_interactions.cpp
  src/infrastructure/engines/workbuddy_engine.cpp
  src/infrastructure/engines/qwen_engine.cpp
  src/infrastructure/engines/opencode_engine.cpp
  src/infrastructure/engines/opencode_store.cpp
  src/infrastructure/engines/pocket_engine.cpp
)

target_include_directories(agent-pocket PRIVATE
  "${CMAKE_CURRENT_SOURCE_DIR}/src"
  "${CMAKE_CURRENT_SOURCE_DIR}/third_party"
  ${AGENT_POCKET_SDK_INCLUDES}
  ${SQLite3_INCLUDE_DIRS}
)

target_link_libraries(agent-pocket PRIVATE ${AGENT_POCKET_SDK_TARGET} ${SQLite3_LIBRARIES})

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
execute_process(
  COMMAND git describe --tags --abbrev=0
  WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/.."
  OUTPUT_VARIABLE _ap_git_tag
  OUTPUT_STRIP_TRAILING_WHITESPACE
  ERROR_QUIET
)
if(_ap_git_tag)
  string(REGEX REPLACE "^v" "" AGENT_POCKET_VERSION "${_ap_git_tag}")
else()
  set(AGENT_POCKET_VERSION "0.3.29")
endif()
get_filename_component(AGENT_POCKET_REPO_DIR "${CMAKE_CURRENT_SOURCE_DIR}/.." ABSOLUTE)

# Compile-time default Astro IM relay config (never committed to git; injected from
# -DAGENT_POCKET_DEFAULT_*, environment variables, or local untracked ../.env).
set(_ap_app_id "")
set(_ap_secret "")
set(_ap_nav "https://web.astro.codepixel.top,https://nav.astro-talk.org")

set(_ap_env_file "${AGENT_POCKET_REPO_DIR}/.env")
if(EXISTS "${_ap_env_file}")
  file(STRINGS "${_ap_env_file}" _ap_env_lines)
  foreach(_line IN LISTS _ap_env_lines)
    string(STRIP "${_line}" _line)
    if(_line STREQUAL "" OR _line MATCHES "^#")
      continue()
    endif()
    if(_line MATCHES "^AGENT_POCKET_APP_ID=(.*)$")
      set(_ap_app_id "${CMAKE_MATCH_1}")
    elseif(_line MATCHES "^AGENT_POCKET_CLIENT_SECRET=(.*)$")
      set(_ap_secret "${CMAKE_MATCH_1}")
    elseif(_line MATCHES "^AGENT_POCKET_NAV_URL=(.*)$")
      set(_ap_nav "${CMAKE_MATCH_1}")
    endif()
  endforeach()
endif()

if(DEFINED ENV{AGENT_POCKET_APP_ID} AND NOT "$ENV{AGENT_POCKET_APP_ID}" STREQUAL "")
  set(_ap_app_id "$ENV{AGENT_POCKET_APP_ID}")
endif()
if(DEFINED ENV{AGENT_POCKET_CLIENT_SECRET} AND NOT "$ENV{AGENT_POCKET_CLIENT_SECRET}" STREQUAL "")
  set(_ap_secret "$ENV{AGENT_POCKET_CLIENT_SECRET}")
endif()
if(DEFINED ENV{AGENT_POCKET_NAV_URL} AND NOT "$ENV{AGENT_POCKET_NAV_URL}" STREQUAL "")
  set(_ap_nav "$ENV{AGENT_POCKET_NAV_URL}")
endif()

set(AGENT_POCKET_DEFAULT_APP_ID "${_ap_app_id}" CACHE STRING "Built-in default IM App ID")
set(AGENT_POCKET_DEFAULT_CLIENT_SECRET "${_ap_secret}" CACHE STRING "Built-in default IM Client Secret")
set(AGENT_POCKET_DEFAULT_NAV_URL "${_ap_nav}" CACHE STRING "Built-in default IM Nav URL")

if(NOT AGENT_POCKET_DEFAULT_APP_ID STREQUAL "" AND NOT AGENT_POCKET_DEFAULT_CLIENT_SECRET STREQUAL "")
  message(STATUS "Built-in default relay credentials: enabled (nav=${AGENT_POCKET_DEFAULT_NAV_URL})")
else()
  message(STATUS "Built-in default relay credentials: disabled (will read ~/.agent-pocket/.env at runtime)")
endif()

target_compile_definitions(agent-pocket PRIVATE
  AGENT_POCKET_VERSION="${AGENT_POCKET_VERSION}"
  AGENT_POCKET_GIT_SHA="${AGENT_POCKET_GIT_SHA}"
  AGENT_POCKET_REPO_DIR="${AGENT_POCKET_REPO_DIR}"
  AGENT_POCKET_DEFAULT_APP_ID="${AGENT_POCKET_DEFAULT_APP_ID}"
  AGENT_POCKET_DEFAULT_CLIENT_SECRET="${AGENT_POCKET_DEFAULT_CLIENT_SECRET}"
  AGENT_POCKET_DEFAULT_NAV_URL="${AGENT_POCKET_DEFAULT_NAV_URL}"
)

if(APPLE)
  target_compile_options(agent-pocket PRIVATE -Wall -Wextra -Wno-unused-parameter)
  target_link_libraries(agent-pocket PRIVATE "-framework IOKit" "-framework CoreFoundation")
  set_target_properties(agent-pocket PROPERTIES
    BUILD_WITH_INSTALL_RPATH TRUE
    INSTALL_RPATH "@executable_path;@executable_path/../lib"
    INSTALL_RPATH_USE_LINK_PATH FALSE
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
