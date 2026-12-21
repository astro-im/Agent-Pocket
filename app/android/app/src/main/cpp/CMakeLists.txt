cmake_minimum_required(VERSION 3.22.1)
project(agent_pocket_bridge LANGUAGES C)

add_library(
  agent_pocket_bridge
  SHARED
  "${CMAKE_CURRENT_SOURCE_DIR}/agent_pocket_bridge.c"
)

target_link_directories(
  agent_pocket_bridge
  PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/../jniLibs/${ANDROID_ABI}"
)

target_link_libraries(agent_pocket_bridge PRIVATE im_net_sdk)
