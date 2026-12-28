# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(bodock_standalone LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "bodock_standalone")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Optional embedded CEF (Chromium Embedded Framework) Windows WebView support.
# Can be enabled via -DBODOCK_ENABLE_CEF=ON or environment variable BODOCK_ENABLE_CEF=1.
set(_bodock_enable_cef_default OFF)
if(DEFINED ENV{BODOCK_ENABLE_CEF} AND "$ENV{BODOCK_ENABLE_CEF}" MATCHES "^(1|ON|TRUE|true|on)$")
  set(_bodock_enable_cef_default ON)
endif()
option(BODOCK_ENABLE_CEF
  "Build and bundle embedded CEF Windows x64 WebView plugin (bodock_cef_webview)"
  ${_bodock_enable_cef_default})

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)
add_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)
# Prevent VS 2022 17.10+ constexpr std::mutex ABI crash (0xC0000005 in MSVCP140.dll < 14.40
# _Mtx_lock offset 0x13028) across the runner and bundled plugins (e.g. webview_windows).
add_compile_definitions(_DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR)

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd4100)
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)

# Embedded CEF WebView static library & subprocess helper wiring.
if(BODOCK_ENABLE_CEF)
  get_filename_component(BODOCK_REPO_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../.." ABSOLUTE)
  set(BODOCK_WINDOWS_CEF_DIR "${BODOCK_REPO_ROOT}/windows_cef")
  if(NOT EXISTS "${BODOCK_WINDOWS_CEF_DIR}/CMakeLists.txt")
    message(FATAL_ERROR
      "BODOCK_ENABLE_CEF=ON was requested, but '${BODOCK_WINDOWS_CEF_DIR}/CMakeLists.txt' was not found.")
  endif()
  add_subdirectory("${BODOCK_WINDOWS_CEF_DIR}" "${CMAKE_CURRENT_BINARY_DIR}/windows_cef")
  target_link_libraries(${BINARY_NAME} PRIVATE bodock_cef_webview)
  target_compile_definitions(${BINARY_NAME} PRIVATE BODOCK_ENABLE_CEF=1)
  add_dependencies(${BINARY_NAME} bodock_cef_helper)
endif()


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy embedded CEF subprocess helper, DLLs, snapshots, and resources (including
# locales/*.pak and resources/*) into the runner output directory for Release,
# Profile, and Debug builds when BODOCK_ENABLE_CEF=ON.
if(BODOCK_ENABLE_CEF)
  install(TARGETS bodock_cef_helper
    RUNTIME DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)

  if(DEFINED BODOCK_CEF_BINARY_DIR AND DEFINED BODOCK_CEF_BINARY_FILES)
    foreach(_cef_bin IN LISTS BODOCK_CEF_BINARY_FILES)
      set(_cef_bin_src "${BODOCK_CEF_BINARY_DIR}/${_cef_bin}")
      if(IS_DIRECTORY "${_cef_bin_src}")
        install(DIRECTORY "${_cef_bin_src}"
          DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
          COMPONENT Runtime)
      elseif(EXISTS "${_cef_bin_src}")
        install(FILES "${_cef_bin_src}"
          DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
          COMPONENT Runtime)
      endif()
    endforeach()
  endif()

  if(DEFINED BODOCK_CEF_RESOURCE_DIR AND DEFINED BODOCK_CEF_RESOURCE_FILES)
    foreach(_cef_res IN LISTS BODOCK_CEF_RESOURCE_FILES)
      set(_cef_res_src "${BODOCK_CEF_RESOURCE_DIR}/${_cef_res}")
      if(IS_DIRECTORY "${_cef_res_src}")
        install(DIRECTORY "${_cef_res_src}"
          DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
          COMPONENT Runtime)
      elseif(EXISTS "${_cef_res_src}")
        install(FILES "${_cef_res_src}"
          DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
          COMPONENT Runtime)
      endif()
    endforeach()
    # Ensure locales/ and resources/ directories are always installed if present.
    if(IS_DIRECTORY "${BODOCK_CEF_RESOURCE_DIR}/locales")
      list(FIND BODOCK_CEF_RESOURCE_FILES "locales" _cef_locales_idx)
      if(_cef_locales_idx EQUAL -1)
        install(DIRECTORY "${BODOCK_CEF_RESOURCE_DIR}/locales"
          DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
          COMPONENT Runtime)
      endif()
    endif()
    if(IS_DIRECTORY "${BODOCK_CEF_RESOURCE_DIR}/resources")
      list(FIND BODOCK_CEF_RESOURCE_FILES "resources" _cef_resources_idx)
      if(_cef_resources_idx EQUAL -1)
        install(DIRECTORY "${BODOCK_CEF_RESOURCE_DIR}/resources"
          DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
          COMPONENT Runtime)
      endif()
    endif()
  endif()
endif()

# Copy the native assets provided by the hook/build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)

# Bundle matching MSVC C++ runtime DLLs (msvcp140.dll / vcruntime140*.dll)
# alongside bodock_standalone.exe so machines with older system MSVCP140.dll
# (e.g. 14.34.x) never encounter ABI mismatches.
set(CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS_SKIP TRUE)
set(CMAKE_INSTALL_UCRT_LIBRARIES FALSE)
include(InstallRequiredSystemLibraries)
if(CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS)
  install(FILES ${CMAKE_INSTALL_SYSTEM_RUNTIME_LIBS}
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    CONFIGURATIONS Profile;Release
    COMPONENT Runtime)
endif()
