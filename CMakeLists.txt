cmake_minimum_required(VERSION 3.22)

find_program(TERMCADE_GOOSE NAMES goose REQUIRED)
find_package(Threads REQUIRED)

if(CMAKE_SYSTEM_NAME STREQUAL "Windows")
    set(TERMCADE_NATIVE windows.goose)
elseif(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    set(TERMCADE_NATIVE posix.goose.in)
    set(TERMCADE_LIBC libc.so.6)
    set(TERMCADE_SIG_BLOCK 0)
    set(TERMCADE_SIG_SETMASK 2)
elseif(CMAKE_SYSTEM_NAME STREQUAL "Darwin")
    set(TERMCADE_NATIVE posix.goose.in)
    set(TERMCADE_LIBC libSystem.B.dylib)
    set(TERMCADE_SIG_BLOCK 1)
    set(TERMCADE_SIG_SETMASK 3)
else()
    message(FATAL_ERROR "Termcade has no native platform adapter for ${CMAKE_SYSTEM_NAME}")
endif()

configure_file(src/native/${TERMCADE_NATIVE} native.goose @ONLY)
configure_file(src/native/backend.goose.in backend.goose @ONLY)
set(output "${CMAKE_CURRENT_BINARY_DIR}/termcade_platform.c")
add_custom_command(OUTPUT "${output}"
    COMMAND "${TERMCADE_GOOSE}" --offline --standalone
        --header "${CMAKE_CURRENT_BINARY_DIR}/termcade_platform.h"
        "${CMAKE_CURRENT_BINARY_DIR}/backend.goose" -o "${output}"
    DEPENDS "${TERMCADE_GOOSE}" "${CMAKE_CURRENT_BINARY_DIR}/backend.goose"
        "${CMAKE_CURRENT_BINARY_DIR}/native.goose"
    VERBATIM)

add_library(termcade_platform STATIC "${output}")
target_compile_definitions(termcade_platform PRIVATE goose_init=termcade_backend_init goose_exit=termcade_backend_exit)
target_link_libraries(termcade_platform PUBLIC Threads::Threads)
if(NOT WIN32)
    target_link_libraries(termcade_platform PUBLIC m ${CMAKE_DL_LIBS})
endif()
