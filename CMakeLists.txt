cmake_minimum_required(VERSION 3.16)
project(vpx_xr_capture LANGUAGES C CXX)

if(NOT WIN32)
  message(FATAL_ERROR "vpx_xr_capture is a Windows (Direct3D 11) OpenXR runtime")
endif()

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

# Ogg Theora encoder (BSD licence, third_party/libtheora + libogg), static.
# The x86 SIMD code uses GCC-style inline assembly: enabled for MinGW/clang, plain C with MSVC.
file(GLOB THEORA_SRC third_party/libtheora/lib/*.c)
list(FILTER THEORA_SRC EXCLUDE REGEX "encoder_disabled\\.c$")
file(GLOB OGG_SRC third_party/libogg/src/*.c)
if(NOT MSVC)
  file(GLOB THEORA_X86 third_party/libtheora/lib/x86/*.c)
  list(APPEND THEORA_SRC ${THEORA_X86})
endif()
add_library(theoraogg STATIC ${THEORA_SRC} ${OGG_SRC})
target_include_directories(theoraogg PUBLIC third_party/libtheora/include third_party/libogg/include PRIVATE third_party/libtheora/lib)
if(NOT MSVC)
  target_compile_definitions(theoraogg PRIVATE OC_X86_ASM OC_X86_64_ASM)
  target_compile_options(theoraogg PRIVATE -w)
endif()
set_property(TARGET theoraogg PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")

add_library(vpx_xr_capture SHARED src/vpx_xr_capture.cpp)
target_include_directories(vpx_xr_capture PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/third_party)
target_compile_definitions(vpx_xr_capture PRIVATE _CRT_SECURE_NO_WARNINGS UNICODE _UNICODE)
target_link_libraries(vpx_xr_capture PRIVATE theoraogg dxgi ole32 windowscodecs user32 opengl32 mfuuid)
if(MSVC)
  target_compile_options(vpx_xr_capture PRIVATE /W4 /wd4100 /utf-8)
  # Static CRT: no dependency on a specific VC++ redistributable
  set_property(TARGET vpx_xr_capture PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
endif()

# Put the DLL next to the runtime manifest and default ini (dist/runtime)
set(DIST_DIR ${CMAKE_CURRENT_SOURCE_DIR}/dist/runtime)
add_custom_command(TARGET vpx_xr_capture POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E make_directory ${DIST_DIR}
  COMMAND ${CMAKE_COMMAND} -E copy_if_different $<TARGET_FILE:vpx_xr_capture> ${DIST_DIR}/vpx_xr_capture.dll)

# Self test (simulates the VPX OpenXR call sequence, no VPX or headset needed)
add_executable(SelfTest src/selftest.cpp)
target_include_directories(SelfTest PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/third_party)
target_compile_definitions(SelfTest PRIVATE _CRT_SECURE_NO_WARNINGS UNICODE _UNICODE)
target_link_libraries(SelfTest PRIVATE d3d11 dxgi)
if(MSVC)
  set_property(TARGET SelfTest PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
else()
  target_link_options(SelfTest PRIVATE -municode)
endif()
add_custom_command(TARGET SelfTest POST_BUILD
  COMMAND ${CMAKE_COMMAND} -E make_directory ${DIST_DIR}
  COMMAND ${CMAKE_COMMAND} -E copy_if_different $<TARGET_FILE:SelfTest> ${DIST_DIR}/SelfTest.exe)

# Version number for the version information of the starters (single place: dist/VERSION.txt)
file(STRINGS ${CMAKE_CURRENT_SOURCE_DIR}/dist/VERSION.txt VPX_VERSION LIMIT_COUNT 1)
string(STRIP "${VPX_VERSION}" VPX_VERSION)

# Starters with an icon: Setup.exe (= Setup.bat, no console) and Capture.exe (= Capture.bat)
foreach(L Setup Capture)
  if(L STREQUAL "Setup")
    add_executable(${L} WIN32 src/launcher/launcher.c src/launcher/launcher.rc)
    target_compile_definitions(${L} PRIVATE LAUNCHER_SETUP)
    target_link_libraries(${L} PRIVATE shell32)
  else()
    add_executable(${L} src/launcher/launcher.c src/launcher/launcher.rc)
  endif()
  target_compile_definitions(${L} PRIVATE _CRT_SECURE_NO_WARNINGS UNICODE _UNICODE VPX_VERSION=${VPX_VERSION})
  target_include_directories(${L} PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/src/launcher)
  if(MSVC)
    set_property(TARGET ${L} PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
    # The manifest (asInvoker) is part of launcher.rc
    target_link_options(${L} PRIVATE /MANIFEST:NO)
  else()
    target_link_options(${L} PRIVATE -municode)
  endif()
  add_custom_command(TARGET ${L} POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different $<TARGET_FILE:${L}> ${CMAKE_CURRENT_SOURCE_DIR}/dist/${L}.exe)
endforeach()
