# Shared Windows x64 embedded CEF (Chromium Embedded Framework) integration for
# Bo-dock Launcher (apps/bodock_class) and Bo-dock Standalone
# (apps/bodock_standalone).
#
# Replaces webview_windows_plugin.dll + WebView2Loader.dll so Windows 10 LTSC
# 2021 classroom/teacher PCs (Yb R64, Ip, Hv 3) without Edge WebView2 Runtime
# can execute .web.BDM modules out of the box.

cmake_minimum_required(VERSION 3.21)

if(NOT CMAKE_SIZEOF_VOID_P EQUAL 8)
  message(FATAL_ERROR "Bodock Windows CEF WebView supports x64 (64-bit) builds only.")
endif()

get_filename_component(BODOCK_REPO_ROOT "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)

# Resolve CEF_ROOT from CMake cache/arg -> environment -> third_party/cef/windows_x64.
if(NOT DEFINED CEF_ROOT OR "${CEF_ROOT}" STREQUAL "")
  if(DEFINED ENV{CEF_ROOT} AND NOT "$ENV{CEF_ROOT}" STREQUAL "")
    file(TO_CMAKE_PATH "$ENV{CEF_ROOT}" CEF_ROOT)
  else()
    set(CEF_ROOT "${BODOCK_REPO_ROOT}/third_party/cef/windows_x64")
  endif()
endif()

option(BODOCK_CEF_AUTO_FETCH
  "Automatically invoke scripts/fetch_cef_windows.ps1 at configure time if CEF_ROOT is missing"
  OFF)

option(BODOCK_CEF_USE_SANDBOX
  "Enable CEF Windows OS sandbox (requires Standard CEF distribution with cef_sandbox.lib)"
  OFF)

if(NOT EXISTS "${CEF_ROOT}/cmake/FindCEF.cmake")
  if(BODOCK_CEF_AUTO_FETCH)
    if(NOT EXISTS "${BODOCK_REPO_ROOT}/scripts/fetch_cef_windows.ps1")
      message(FATAL_ERROR
        "BODOCK_CEF_AUTO_FETCH=ON was requested, but scripts/fetch_cef_windows.ps1 does not exist. "
        "Provide a local CEF distribution via -DCEF_ROOT=<path>.")
    endif()
    find_program(BODOCK_PWSH_EXE NAMES pwsh powershell REQUIRED)
    message(STATUS "CEF SDK missing at ${CEF_ROOT}; fetching via scripts/fetch_cef_windows.ps1...")
    execute_process(
      COMMAND "${BODOCK_PWSH_EXE}" -NoProfile -ExecutionPolicy Bypass
              -File "${BODOCK_REPO_ROOT}/scripts/fetch_cef_windows.ps1"
              -OutDir "${CEF_ROOT}"
      RESULT_VARIABLE _cef_fetch_rc
    )
    if(NOT _cef_fetch_rc EQUAL 0)
      message(FATAL_ERROR "Failed to fetch CEF Windows x64 SDK (exit ${_cef_fetch_rc}).")
    endif()
  endif()
endif()

if(NOT EXISTS "${CEF_ROOT}/cmake/FindCEF.cmake")
  message(FATAL_ERROR
    "CEF Windows x64 distribution not found at '${CEF_ROOT}'.\n"
    "Provide CEF_ROOT before building Windows targets:\n"
    "  cmake ... -DCEF_ROOT=<path/to/cef_binary_windows64>\n"
    "(or set the CEF_ROOT environment variable).")
endif()

# Match Flutter Windows dynamic MSVC runtime (/MD in Release/Profile, /MDd in Debug).
if(CMAKE_BUILD_TYPE STREQUAL "Debug")
  set(_bodock_default_cef_crt "/MDd")
else()
  set(_bodock_default_cef_crt "/MD")
endif()
set(CEF_RUNTIME_LIBRARY_FLAG "${_bodock_default_cef_crt}" CACHE STRING
    "MSVC CRT flag for libcef_dll_wrapper matching Flutter")
set(USE_SANDBOX ${BODOCK_CEF_USE_SANDBOX} CACHE BOOL
    "Enable CEF Windows sandbox (requires cef_sandbox.lib)" FORCE)
set(USE_ATL OFF CACHE BOOL "Disable ATL requirement on VS Build Tools without ATLMFC" FORCE)

list(APPEND CMAKE_MODULE_PATH "${CEF_ROOT}/cmake")
find_package(CEF REQUIRED)

# Minimal CEF only ships Release/libcef.lib (no Debug/libcef.lib); fall back to
# CEF_LIB_RELEASE when CEF_LIB_DEBUG is absent.
set(_bodock_cef_lib_debug "${CEF_LIB_RELEASE}")
if(DEFINED CEF_LIB_DEBUG AND EXISTS "${CEF_LIB_DEBUG}")
  set(_bodock_cef_lib_debug "${CEF_LIB_DEBUG}")
endif()

if(NOT TARGET libcef_lib)
  ADD_LOGICAL_TARGET("libcef_lib" "${_bodock_cef_lib_debug}" "${CEF_LIB_RELEASE}")
  set_target_properties(libcef_lib PROPERTIES
    IMPORTED_LOCATION_PROFILE "${CEF_LIB_RELEASE}"
  )
endif()

if(NOT TARGET libcef_dll_wrapper)
  add_subdirectory("${CEF_LIBCEF_DLL_WRAPPER_PATH}" "${CMAKE_CURRENT_BINARY_DIR}/libcef_dll_wrapper")
  set_property(TARGET libcef_dll_wrapper PROPERTY
    MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>DLL")
  # Ensure Flutter's Profile configuration receives the same /MD + NDEBUG flags as Release.
  target_compile_options(libcef_dll_wrapper PRIVATE
    $<$<AND:$<COMPILE_LANGUAGE:C>,$<CONFIG:Profile>>:${CEF_COMPILER_FLAGS_RELEASE} ${CEF_C_COMPILER_FLAGS_RELEASE}>
    $<$<AND:$<COMPILE_LANGUAGE:CXX>,$<CONFIG:Profile>>:${CEF_COMPILER_FLAGS_RELEASE} ${CEF_CXX_COMPILER_FLAGS_RELEASE}>
  )
  target_compile_definitions(libcef_dll_wrapper PRIVATE
    $<$<CONFIG:Profile>:${CEF_COMPILER_DEFINES_RELEASE}>
  )
endif()

# 1. Lightweight subprocess helper executable (bodock_cef_helper.exe).
if(NOT TARGET bodock_cef_helper)
  add_executable(bodock_cef_helper WIN32
    "${CMAKE_CURRENT_LIST_DIR}/bodock_cef_helper_main.cpp"
  )
  SET_EXECUTABLE_TARGET_PROPERTIES(bodock_cef_helper)
  set_property(TARGET bodock_cef_helper PROPERTY
    MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>DLL")
  target_compile_options(bodock_cef_helper PRIVATE
    /utf-8
    $<$<CONFIG:Profile>:${CEF_COMPILER_FLAGS_RELEASE} ${CEF_CXX_COMPILER_FLAGS_RELEASE}>
  )
  target_compile_definitions(bodock_cef_helper PRIVATE
    _DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR
    $<$<CONFIG:Profile>:${CEF_COMPILER_DEFINES_RELEASE}>
    $<$<BOOL:${BODOCK_CEF_USE_SANDBOX}>:CEF_USE_SANDBOX>
  )
  target_link_libraries(bodock_cef_helper PRIVATE
    libcef_lib
    libcef_dll_wrapper
    ${CEF_STANDARD_LIBS}
  )
  if(BODOCK_CEF_USE_SANDBOX AND DEFINED CEF_SANDBOX_STANDARD_LIBS)
    target_link_libraries(bodock_cef_helper PRIVATE ${CEF_SANDBOX_STANDARD_LIBS})
  endif()
endif()

# 2. Browser-process Flutter bridge static library linked into the app runner.
add_library(bodock_cef_webview STATIC
  "${CMAKE_CURRENT_LIST_DIR}/bodock_cef_webview_plugin.h"
  "${CMAKE_CURRENT_LIST_DIR}/bodock_cef_webview_plugin.cpp"
)
apply_standard_settings(bodock_cef_webview)
set_property(TARGET bodock_cef_webview PROPERTY
  MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>DLL")
target_compile_features(bodock_cef_webview PRIVATE cxx_std_20)
target_compile_options(bodock_cef_webview PRIVATE /utf-8)
target_compile_definitions(bodock_cef_webview PRIVATE
  NOMINMAX
  WIN32_LEAN_AND_MEAN
  __STDC_CONSTANT_MACROS
  __STDC_FORMAT_MACROS
  _DISABLE_CONSTEXPR_MUTEX_CONSTRUCTOR
  $<$<BOOL:${BODOCK_CEF_USE_SANDBOX}>:CEF_USE_SANDBOX>
)
target_include_directories(bodock_cef_webview PUBLIC
  "${CMAKE_CURRENT_LIST_DIR}"
)
target_include_directories(bodock_cef_webview SYSTEM PRIVATE
  "${CEF_INCLUDE_PATH}"
)
target_link_libraries(bodock_cef_webview PUBLIC
  flutter
  flutter_wrapper_app
  libcef_lib
  libcef_dll_wrapper
  ${CEF_STANDARD_LIBS}
  shell32.lib
)
if(BODOCK_CEF_USE_SANDBOX AND DEFINED CEF_SANDBOX_STANDARD_LIBS)
  target_link_libraries(bodock_cef_webview PUBLIC ${CEF_SANDBOX_STANDARD_LIBS})
endif()
add_dependencies(bodock_cef_webview flutter_assemble bodock_cef_helper)

# Export variables for top-level Windows CMakeLists.txt install() rules.
set(BODOCK_CEF_HELPER_TARGET "bodock_cef_helper" PARENT_SCOPE)
set(BODOCK_CEF_BINARY_DIR "${CEF_BINARY_DIR_RELEASE}" PARENT_SCOPE)
set(BODOCK_CEF_RESOURCE_DIR "${CEF_RESOURCE_DIR}" PARENT_SCOPE)
set(BODOCK_CEF_BINARY_FILES "${CEF_BINARY_FILES}" PARENT_SCOPE)
set(BODOCK_CEF_RESOURCE_FILES "${CEF_RESOURCE_FILES}" PARENT_SCOPE)
