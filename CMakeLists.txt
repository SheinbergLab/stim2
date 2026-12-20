cmake_minimum_required(VERSION 3.15)
set(CMAKE_CXX_STANDARD 17)

if(NOT DEFINED PROJECT_VERSION)
    set(PROJECT_VERSION 0.0.0)
endif()
project(stim2 VERSION ${PROJECT_VERSION})

set(CMAKE_BUILD_TYPE Release)
# Uncomment for debug builds:
# set(CMAKE_BUILD_TYPE Debug)

# Platform detection for GLES
option(STIM2_USE_GLES "use GLES" OFF)
if (CMAKE_SYSTEM_NAME MATCHES "Linux")
    if(CMAKE_SYSTEM_PROCESSOR MATCHES "aarch" OR CMAKE_SYSTEM_PROCESSOR MATCHES "arm")
        message(STATUS "Linux and aarch/arm -- assuming Raspberry Pi, setting STIM2_USE_GLES.")
        set(STIM2_USE_GLES ON)
    endif()
endif()
message(STATUS "${CMAKE_SYSTEM_NAME} and ${CMAKE_SYSTEM_PROCESSOR}: STIM2_USE_GLES=${STIM2_USE_GLES}")

if (STIM2_USE_GLES)
    add_definitions(-DSTIM2_USE_GLES)
endif()

# ImGui configuration
add_definitions(-DIMGUI_IMPL_OPENGL_LOADER_GLAD)
set(IMGUI_DIR "imgui")

# =============================================================================
# uWebSockets and uSockets setup
# =============================================================================
include(FetchContent)

# Set timeouts for FetchContent
set(FETCHCONTENT_QUIET OFF)
set(CMAKE_TIMEOUT 120)

FetchContent_Declare(
    uwebsockets
    GIT_REPOSITORY https://github.com/uNetworking/uWebSockets.git
    GIT_TAG        v20.62.0
    GIT_SHALLOW    TRUE
    GIT_SUBMODULES ""
    TIMEOUT        120
)

FetchContent_Declare(
    usockets
    GIT_REPOSITORY https://github.com/uNetworking/uSockets.git
    GIT_TAG        v0.8.8
    GIT_SHALLOW    TRUE
    GIT_SUBMODULES ""
    TIMEOUT        120
)

FetchContent_Declare(
    json
    GIT_REPOSITORY https://github.com/nlohmann/json.git
    GIT_TAG        v3.11.3
    GIT_SHALLOW    TRUE
)

FetchContent_MakeAvailable(usockets uwebsockets json)

# Add uWebSockets include directories
include_directories(${uwebsockets_SOURCE_DIR}/src)
include_directories(${usockets_SOURCE_DIR}/src)

# Disable SSL support in uWebSockets (we don't need it)
add_definitions(-DUWS_NO_ZLIB)
add_definitions(-DLIBUS_NO_SSL)

# Build uSockets library
set(USOCKETS_SOURCES
    ${usockets_SOURCE_DIR}/src/bsd.c
    ${usockets_SOURCE_DIR}/src/context.c
    ${usockets_SOURCE_DIR}/src/loop.c
    ${usockets_SOURCE_DIR}/src/socket.c
)

# Platform-specific event loop.
# Only Windows uses the libuv backend. macOS/BSD use kqueue and Linux uses
# epoll -- both are implemented in epoll_kqueue.c -- so neither needs libuv.
if(WIN32)
    list(APPEND USOCKETS_SOURCES ${usockets_SOURCE_DIR}/src/eventing/libuv.c)
    set(WITH_LIBUV 1)
else()
    list(APPEND USOCKETS_SOURCES ${usockets_SOURCE_DIR}/src/eventing/epoll_kqueue.c)
    set(WITH_LIBUV 0)
endif()

# Check for additional source files
if(EXISTS ${usockets_SOURCE_DIR}/src/loop_data.c)
    list(APPEND USOCKETS_SOURCES ${usockets_SOURCE_DIR}/src/loop_data.c)
endif()

# NOTE: NOT adding SSL support - we don't need it for stim2
# (SSL files would be src/crypto/openssl.c and src/crypto/sni_tree.cpp)

message(STATUS "Building uSockets with sources: ${USOCKETS_SOURCES}")

# Create uSockets library
add_library(usockets STATIC ${USOCKETS_SOURCES})

# NO SSL support - we don't need it for stim2
# (This avoids OpenSSL dependency)

# Platform-specific event loop configuration
if(WIN32)
    target_compile_definitions(usockets PRIVATE LIBUS_USE_LIBUV)
    set(USOCKETS_LIBS ws2_32)
elseif(APPLE)
    # kqueue is uSockets' native (and default) backend on macOS -- no libuv.
    target_compile_definitions(usockets PRIVATE LIBUS_USE_KQUEUE)
    set(USOCKETS_LIBS)
else()
    target_compile_definitions(usockets PRIVATE LIBUS_USE_EPOLL)
    set(USOCKETS_LIBS)
endif()

# Add compile flags for uSockets
if(NOT WIN32)
    target_compile_options(usockets PRIVATE 
        $<$<COMPILE_LANGUAGE:C>:-std=c11>
        -flto
    )
endif()

# =============================================================================
# Platform-specific include and link directories
# =============================================================================
if(WIN32)
    include_directories(c:/usr/local/include)
    link_directories(c:/usr/local/lib/$ENV{VSCMD_ARG_TGT_ARCH})
    add_definitions(-DNOMINMAX -D_WIN32)
elseif(APPLE)
    include_directories(
        "/usr/local/include" 
        "/opt/homebrew/include" 
        "/opt/homebrew/include/tcl-tk" 
    )
    link_directories("/usr/local/lib" "/opt/homebrew/lib")
else()
    include_directories(/usr/local/include)
    link_directories(/usr/local/lib)
    set(LIBDL dl)
endif()

# =============================================================================
# Main executable
# =============================================================================
set(STIM2_SOURCES
    src/stim2.cpp
    src/objgroup.c
    src/objname.c
    src/grobj.c
    src/animate.cpp
    src/tclproc.c
    src/prmutil.c
    src/timer.cpp
    src/swapsync.cpp
    src/framelog.cpp
    src/mirror.cpp
    src/overlay.cpp
    src/postpass.cpp
    src/latedraw.cpp
    src/glad.c
    src/rawapi.c
    src/diagnostics.cpp
    src/WebSocketServer.cpp
    src/TclCompletion.cpp
    ${IMGUI_DIR}/imgui.cpp
    ${IMGUI_DIR}/imgui_draw.cpp
    ${IMGUI_DIR}/imgui_tables.cpp
    ${IMGUI_DIR}/imgui_widgets.cpp
    ${IMGUI_DIR}/backends/imgui_impl_glfw.cpp
    ${IMGUI_DIR}/backends/imgui_impl_opengl3.cpp
)

if(APPLE)
    list(APPEND STIM2_SOURCES src/SleepWakeHandler.mm)
    add_executable(stim2 MACOSX_BUNDLE ${STIM2_SOURCES})
else()
    add_executable(stim2 ${STIM2_SOURCES})
endif()

# The release string the binary reports through the `stimVersion` Tcl
# command (tclproc.c): CI passes the git tag as PROJECT_VERSION, a local
# configure gets the 0.0.0 default above. ESS records it in stim/script.
target_compile_definitions(stim2 PRIVATE STIM2_VERSION="${PROJECT_VERSION}")

# The live-mirror driver, embedded for `stim2 --mirror` (src/mirror.cpp):
# tools/lib/framelock.tcl, tools/lib/inputlay.tcl and tools/mirror/mirror.tcl as byte arrays in a
# generated header, so the binary carries the driver its features match.
# The .tcl files stay the source (the separate driver and replay.tcl use
# them as they are); a change to either reconfigures and regenerates.
set(MIRROR_EMBED_H ${CMAKE_BINARY_DIR}/generated/mirror_embed.h)
set(MIRROR_EMBED_SRC framelock tools/lib/framelock.tcl inputlay tools/lib/inputlay.tcl
    mirror tools/mirror/mirror.tcl
    discover tools/mirror/discover.tcl)
set(_mirror_embed "/* generated by CMakeLists.txt from the files named below; do not edit */\n")
while(MIRROR_EMBED_SRC)
    list(POP_FRONT MIRROR_EMBED_SRC _name _file)
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS ${CMAKE_SOURCE_DIR}/${_file})
    file(READ ${CMAKE_SOURCE_DIR}/${_file} _hex HEX)
    string(REGEX REPLACE "([0-9a-f][0-9a-f])" "0x\\1," _hex "${_hex}")
    string(APPEND _mirror_embed "/* ${_file} */\nstatic const unsigned char embed_${_name}_tcl[] = {${_hex}0x00};\n")
endwhile()
# written only when it changed, so an unrelated reconfigure rebuilds nothing
set(_mirror_old "")
if(EXISTS ${MIRROR_EMBED_H})
    file(READ ${MIRROR_EMBED_H} _mirror_old)
endif()
if(NOT _mirror_old STREQUAL _mirror_embed)
    file(WRITE ${MIRROR_EMBED_H} "${_mirror_embed}")
endif()
target_include_directories(stim2 PRIVATE ${CMAKE_BINARY_DIR}/generated)

# Unit check of the draw-late scheduler arithmetic (src/latedraw.cpp is
# pure: no GL, no Tcl), so it runs without a display:
#     ctest --test-dir build -R latedraw      (or ./build/latedraw_check)
enable_testing()
add_executable(latedraw_check tests/latedraw_check.cpp src/latedraw.cpp)
target_include_directories(latedraw_check PRIVATE ${CMAKE_SOURCE_DIR}/src)
add_test(NAME latedraw_check COMMAND latedraw_check)

# ... and of the CRS T-Lock packet the tlock stimdll draws (docs/tlock.md),
# against Psychtoolbox's encoder:
#     ctest --test-dir build -R tlock
add_executable(tlock_packet_check tests/tlock_packet_check.cpp)
target_include_directories(tlock_packet_check PRIVATE ${CMAKE_SOURCE_DIR}/stimdlls/src)
add_test(NAME tlock_packet_check COMMAND tlock_packet_check)

# The vendored imgui (1.84-era) zeroes its own structs with memset inside
# inline constructors; clang 17+ flags that (-Wnontrivial-memcall) in every
# unit that includes imgui.h. Upstream cast it away years later, and the
# API churn between 1.84 and current is not worth taking for a GUI we
# barely use. So: imgui's headers are SYSTEM headers for stim2 (silences
# the warning in our own units), and imgui's own units drop that one
# warning, guarded on the compiler knowing the flag.
target_include_directories(stim2 SYSTEM PRIVATE ${IMGUI_DIR} ${IMGUI_DIR}/backends)
include(CheckCXXCompilerFlag)
check_cxx_compiler_flag(-Wno-nontrivial-memcall HAVE_WNO_NONTRIVIAL_MEMCALL)
if(HAVE_WNO_NONTRIVIAL_MEMCALL)
    set_source_files_properties(
        ${IMGUI_DIR}/imgui.cpp
        ${IMGUI_DIR}/imgui_draw.cpp
        ${IMGUI_DIR}/imgui_tables.cpp
        ${IMGUI_DIR}/imgui_widgets.cpp
        ${IMGUI_DIR}/backends/imgui_impl_glfw.cpp
        ${IMGUI_DIR}/backends/imgui_impl_opengl3.cpp
        PROPERTIES COMPILE_OPTIONS "-Wno-nontrivial-memcall")
endif()

# Export symbols for shared objects loaded at runtime
set_property(TARGET stim2 PROPERTY ENABLE_EXPORTS ON)

# =============================================================================
# Wayland presentation-time protocol (swapsync's ground-truth flip timestamps
# under cage/Weston/labwc).  Optional: without wayland dev files the build
# still succeeds and swapsync falls back to glFinish at runtime.
# =============================================================================
if(CMAKE_SYSTEM_NAME MATCHES "Linux")
    find_package(PkgConfig QUIET)
    if(PkgConfig_FOUND)
        pkg_check_modules(WAYLAND_CLIENT QUIET wayland-client)
        pkg_get_variable(WAYLAND_PROTOCOLS_DIR wayland-protocols pkgdatadir)
        find_program(WAYLAND_SCANNER wayland-scanner)
    endif()
    if(WAYLAND_CLIENT_FOUND AND WAYLAND_SCANNER)
        # Prefer the system's copy; fall back to the vendored one (Debian's
        # wayland-protocols 1.47) so builds without the wayland-protocols
        # package -- including the release CI containers -- still get flip
        # feedback support.
        set(PRESENTATION_TIME_XML
            ${WAYLAND_PROTOCOLS_DIR}/stable/presentation-time/presentation-time.xml)
        if(NOT WAYLAND_PROTOCOLS_DIR OR NOT EXISTS ${PRESENTATION_TIME_XML})
            set(PRESENTATION_TIME_XML
                ${CMAKE_CURRENT_SOURCE_DIR}/deps/wayland-protocols/presentation-time.xml)
        endif()
        if(EXISTS ${PRESENTATION_TIME_XML})
            set(WLGEN_DIR ${CMAKE_CURRENT_BINARY_DIR}/wayland-gen)
            file(MAKE_DIRECTORY ${WLGEN_DIR})
            add_custom_command(
                OUTPUT ${WLGEN_DIR}/presentation-time-client-protocol.h
                       ${WLGEN_DIR}/presentation-time-protocol.c
                COMMAND ${WAYLAND_SCANNER} client-header ${PRESENTATION_TIME_XML}
                        ${WLGEN_DIR}/presentation-time-client-protocol.h
                COMMAND ${WAYLAND_SCANNER} private-code ${PRESENTATION_TIME_XML}
                        ${WLGEN_DIR}/presentation-time-protocol.c
                DEPENDS ${PRESENTATION_TIME_XML}
                COMMENT "Generating wayland presentation-time protocol code")
            target_sources(stim2 PRIVATE ${WLGEN_DIR}/presentation-time-protocol.c)
            target_include_directories(stim2 PRIVATE ${WLGEN_DIR}
                ${WAYLAND_CLIENT_INCLUDE_DIRS})
            target_compile_definitions(stim2 PRIVATE STIM2_HAVE_WAYLAND_PRESENTATION)
            target_link_libraries(stim2 ${WAYLAND_CLIENT_LIBRARIES})
            message(STATUS "swapsync: wayland presentation-time enabled")
        else()
            message(STATUS "swapsync: presentation-time.xml not found; wayland flip feedback disabled")
        endif()
    else()
        message(STATUS "swapsync: wayland-client/protocols/scanner not found; wayland flip feedback disabled")
    endif()
endif()

# =============================================================================
# Dependencies
# =============================================================================
set(OpenGL_GL_PREFERENCE GLVND)
find_package(OpenGL REQUIRED)
include_directories(${OPENGL_INCLUDE_DIR} ${TCL_INCLUDE_DIR} src)

# =============================================================================
# Platform-specific library configuration
# =============================================================================
if(WIN32)
    set(GLFW_LIB glfw3)
    set(TCLLIB tcl90)
    set(DEF_FILE "${CMAKE_CURRENT_SOURCE_DIR}/src/stim2.def")
    set(CMAKE_EXE_LINKER_FLAGS "${CMAKE_EXE_LINKER_FLAGS} /NODEFAULTLIB:MSVCRTD /def:${DEF_FILE}")
    
    target_link_libraries(stim2 
        ${GLFW_LIB} 
        ${TCLLIB} 
        ${OPENGL_LIBRARIES} 
        zlibstatic
        usockets
        ${USOCKETS_LIBS}
        nlohmann_json::nlohmann_json
    )
    
elseif(APPLE)
    find_library(GLFW_LIB NAMES "libglfw3.a" REQUIRED)
    include(${CMAKE_CURRENT_SOURCE_DIR}/cmake/tcl9.cmake)
    set(TCLLIB ${LIBTCL})
    
    get_filename_component(LIBTCL_ACTUAL ${TCLLIB} REALPATH)
    get_filename_component(LIBTCL_DIR ${LIBTCL_ACTUAL} DIRECTORY)
    
    set(CMAKE_EXE_LINKER_FLAGS "${CMAKE_EXE_LINKER_FLAGS} -framework Cocoa -framework IOKit -framework OpenGL -framework QuartzCore")
    
    # Export symbols for dynamically loaded modules (stimdlls)
    set(CMAKE_EXE_LINKER_FLAGS "${CMAKE_EXE_LINKER_FLAGS} -Wl,-export_dynamic")
    
    target_link_libraries(stim2 
        ${GLFW_LIB} 
        ${TCLLIB} 
        ${OPENGL_LIBRARIES} 
        z
        usockets
        ${USOCKETS_LIBS}
        nlohmann_json::nlohmann_json
    )
    
else()
    # Linux
    set(GLFW_LIB glfw3)
    find_library(GLFW NAMES "libglfw3.a")
    find_library(LIBDL dl REQUIRED)
    find_library(LIBPTHREAD pthread REQUIRED)
    include(${CMAKE_CURRENT_SOURCE_DIR}/cmake/tcl9.cmake)
    set(TCLLIB ${LIBTCL})
    
    add_link_options("-rdynamic")
    
    target_link_libraries(stim2
        ${GLFW_LIB}
        ${TCLLIB}
        ${OPENGL_LIBRARIES}
        ${LIBDL}
        ${LIBPTHREAD}
        z
        usockets
        ${USOCKETS_LIBS}
        nlohmann_json::nlohmann_json
    )

    # Load the Tcl we ship, from stim2's own directory.
    #
    # stim2 is linked against the Tcl built from deps/tcl (9.1). No distro
    # packages libtcl9.1, so there is nothing for a Depends: to pull in, and a
    # stim2-only box has no other copy to find. The deb therefore installs the
    # very library the binary was linked against into /usr/local/stim2/lib (see
    # the install rule below), and DT_RUNPATH -- searched before the ld cache --
    # points there.
    #
    # Deliberately NOT at /usr/local/lib: dserv's deb owns
    # /usr/local/lib/libtcl9.1.so, and two packages claiming one file is a hard
    # dpkg unpack conflict on any rig that has both. A private copy also ends
    # the old arch-dependent lottery over which libtcl the ld cache listed
    # first (measured 2026-08-12: hm-0 resolved to apt's, office-stim to
    # /usr/local/lib).
    set_target_properties(stim2 PROPERTIES INSTALL_RPATH "/usr/local/stim2/lib")
endif()

# =============================================================================
# Installation
# =============================================================================
set(CPACK_PACKAGE_NAME stim2)
set(CPACK_PACKAGE_DESCRIPTION_SUMMARY "Multiplatform OpenGL presentation program.")
set(CPACK_PACKAGE_CONTACT SheinbergLab)
set(CPACK_PACKAGE_VENDOR SheinbergLab)
set(CPACK_COMPONENTS_ALL stim2)

if(WIN32)
    install(TARGETS stim2 DESTINATION bin)
    
elseif(APPLE)
    # macOS bundle configuration
    set_target_properties(stim2 PROPERTIES
        MACOSX_BUNDLE TRUE
        MACOSX_BUNDLE_BUNDLE_NAME stim2
        MACOSX_BUNDLE_BUNDLE_VERSION ${PROJECT_VERSION}
        MACOSX_BUNDLE_GUI_IDENTIFIER org.sheinberglab.stim2
        MACOSX_BUNDLE_ICON_FILE stim2
    )
    
    # Copy app icon
    target_sources(stim2 PRIVATE ${CMAKE_SOURCE_DIR}/macos/stim2.icns)
    set_source_files_properties(${CMAKE_SOURCE_DIR}/macos/stim2.icns 
        PROPERTIES MACOSX_PACKAGE_LOCATION "Resources")
    
    set(CMAKE_SKIP_RPATH TRUE)
    set(APP_BUNDLE ${CMAKE_BINARY_DIR}/Release/stim2.app)
    
    # Fix up bundle
    install(
        CODE "include(BundleUtilities)
        set(BU_CHMOD_BUNDLE_ITEMS ON)
        fixup_bundle(\"${APP_BUNDLE}\" \"\" \"\")"
        COMPONENT stim2
    )
    
    # Copy TCL library files
    if(LIBTCL_DIR)
        install(
            DIRECTORY ${LIBTCL_DIR}/tcl${TCL_MM}/
            DESTINATION ${APP_BUNDLE}/Contents/lib/tcl${TCL_MM}
            COMPONENT stim2
        )
	# Tcl 9 splits the stdlib: traditional packages live in tcl9.N/
        # but Tcl Modules (msgcat, http, etc.) live in tcl9/. Bundle both
        # so the app has full stdlib coverage in the self-contained .app.
        install(
            DIRECTORY ${LIBTCL_DIR}/tcl9/
            DESTINATION ${APP_BUNDLE}/Contents/lib/tcl9
            COMPONENT stim2
	    OPTIONAL
        )	
    endif()
    
    # Add stimdlls
    file(GLOB STIMDLLS stimdlls/build/Release/*.dylib)
    message("Bundling STIMDLLS: ${STIMDLLS}")
    install(
        FILES ${STIMDLLS}
        DESTINATION ${APP_BUNDLE}/Contents/MacOS/stimdlls
        COMPONENT stim2
    )
    
    # Add shaders
    file(GLOB STIM_SHADERS shaders/*.glsl)
    message("Bundling shaders: ${STIM_SHADERS}")
    install(
        FILES ${STIM_SHADERS}
        DESTINATION ${APP_BUNDLE}/Contents/Resources/shaders
        COMPONENT stim2
    )
    # ... and the post-pass shaders (docs/shaderpass.md)
    install(DIRECTORY shaders/passes
        DESTINATION ${APP_BUNDLE}/Contents/Resources/shaders
        FILES_MATCHING PATTERN "*.glsl"
    )
    
    # Add modules (Tcl modules for workspace system)
    message("Bundling modules from modules/")
    install(
        DIRECTORY modules/
        DESTINATION ${APP_BUNDLE}/Contents/Resources/modules
        COMPONENT stim2
        FILES_MATCHING 
        PATTERN "*.tm"
    )
    
    # Add examples
    message("Bundling examples from examples/")
    install(
        DIRECTORY examples/
        DESTINATION ${APP_BUNDLE}/Contents/Resources/examples
        COMPONENT stim2
        FILES_MATCHING 
        PATTERN "*.tcl"
        PATTERN "INDEX"
    )

    # Add assets
    message("Bundling assets from assets/")
    install(
        DIRECTORY assets/
        DESTINATION ${APP_BUNDLE}/Contents/Resources/assets
        COMPONENT stim2
    )

    # Add fonts
    message("Bundling fonts from fonts/")
    install(
        DIRECTORY fonts/
        DESTINATION ${APP_BUNDLE}/Contents/Resources/fonts
        COMPONENT stim2
    )

    # The replay, render-server and live-mirror drivers (dlsh scripts), as
    # on Linux; the Linux-only setup (install-mirror.sh, the X11 launcher,
    # systemd units) stays out.  dlsh .../Contents/Resources/tools/mirror/mirror.tcl
    # -dserv HOST -launch starts this app's stim2 (docs/mirror.md).
    install(
        DIRECTORY tools/lib tools/replay tools/render tools/mirror
        DESTINATION ${APP_BUNDLE}/Contents/Resources/tools
        COMPONENT stim2
        PATTERN "systemd" EXCLUDE
        PATTERN "*.sh" EXCLUDE
    )

    # Add config
    set(CONFIG_SCRIPT config/stim2.cfg)
    message("Bundling config script: ${CONFIG_SCRIPT}")
    install(
        FILES ${CONFIG_SCRIPT}
        DESTINATION ${APP_BUNDLE}/Contents/Resources
        COMPONENT stim2
    )
    
    # Add www directory for WebSocket console (preserves subdirectories)
    message("Bundling web console from www/")
    install(
        DIRECTORY www/
        DESTINATION ${APP_BUNDLE}/Contents/Resources/www
        COMPONENT stim2
        FILES_MATCHING 
        PATTERN "*.html"
        PATTERN "*.css"
        PATTERN "*.js"
    )
    
    # Bundle dlsh.zip inside the app so it is self-contained. It must go in
    # Contents/Resources (NOT Contents/MacOS) -- macOS code signing treats
    # everything in Contents/MacOS as a code object, so a data file there makes
    # the signature invalid and notarization fails.
    # At runtime stim2 still prefers $DLSH_LIBRARY and /usr/local/dlsh/dlsh.zip
    # over this copy (see load_local_packages in stim2.cpp), so this is just
    # the fallback that lets the app run with no separate dlsh install.
    set(DLSH_ZIP "/usr/local/dlsh/dlsh.zip" CACHE FILEPATH
        "Path to dlsh.zip to bundle inside the app")
    if(EXISTS "${DLSH_ZIP}")
        message(STATUS "Bundling dlsh.zip from ${DLSH_ZIP}")
        install(
            FILES ${DLSH_ZIP}
            DESTINATION ${APP_BUNDLE}/Contents/Resources
            COMPONENT stim2
        )
    else()
        message(WARNING "dlsh.zip not found at ${DLSH_ZIP}; "
            "the app will rely on /usr/local/dlsh/dlsh.zip at runtime")
    endif()

    # Make stimdlls relocatable
    set(DYLIBBUNDLER_COMMAND "dylibbundler --bundle-deps -s /usr/local/lib -s deps/bink/lib/macos --dest-dir ${APP_BUNDLE}/Contents/Frameworks --install-path @rpath")
    install(
        CODE "file(GLOB BUNDLE_STIMDLLS ${APP_BUNDLE}/Contents/MacOS/stimdlls/*.dylib)"
        CODE "list(JOIN BUNDLE_STIMDLLS \" -x \" FIX_FILES)"
        CODE "separate_arguments(FIX_FILES_ARGS UNIX_COMMAND \$\{FIX_FILES\})"
        CODE "message(\"Fixing stimdlls:\")"
        CODE "execute_process(COMMAND_ECHO STDOUT COMMAND ${DYLIBBUNDLER_COMMAND} -x \$\{FIX_FILES_ARGS\})"
        CODE "execute_process(COMMAND_ECHO STDOUT COMMAND ${CMAKE_INSTALL_NAME_TOOL} -add_rpath @executable_path/../Frameworks $<TARGET_FILE:stim2>)"
        CODE "execute_process(COMMAND_ECHO STDOUT COMMAND rm -f ${APP_BUNDLE}/Contents/Frameworks/libdlsh.dylib)"
        COMPONENT stim2
    )
    
    # Code signing (if configured)
    if(DEFINED "CMAKE_XCODE_ATTRIBUTE_DEVELOPMENT_TEAM")
        set(CMAKE_XCODE_ATTRIBUTE_OTHER_CODE_SIGN_FLAGS "--strict --timestamp --options=runtime")
        set(CMAKE_XCODE_ATTRIBUTE_CODE_SIGN_INJECT_BASE_ENTITLEMENTS "NO")
        set(CMAKE_XCODE_ATTRIBUTE_CODE_SIGN_STYLE "Manual")
        set(CMAKE_OSX_DEPLOYMENT_TARGET "14.0")
        set(CMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY "Developer ID Application")
        
        set(CODESIGN_COMMAND /usr/bin/codesign --force --verify ${CMAKE_XCODE_ATTRIBUTE_OTHER_CODE_SIGN_FLAGS} --entitlements ${CMAKE_CURRENT_SOURCE_DIR}/macos/stim2.entitlements --sign)
        install(
            CODE "file(GLOB BUNDLE_DYLIBS ${APP_BUNDLE}/Contents/Frameworks/*.dylib)"
            CODE "execute_process(COMMAND ${CODESIGN_COMMAND} \"${CMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY}\" \$\{BUNDLE_DYLIBS\})"
            CODE "file(GLOB BUNDLE_STIMDLLS ${APP_BUNDLE}/Contents/MacOS/stimdlls/*.dylib)"
            CODE "execute_process(COMMAND ${CODESIGN_COMMAND} \"${CMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY}\" \$\{BUNDLE_STIMDLLS\})"
            CODE "execute_process(COMMAND ${CODESIGN_COMMAND} \"${CMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY}\" ${APP_BUNDLE}/Contents/MacOS/stim2)"
            CODE "execute_process(COMMAND ${CODESIGN_COMMAND} \"${CMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY}\" ${APP_BUNDLE})"
            COMPONENT stim2
        )
    endif()
    
    install(TARGETS stim2 BUNDLE DESTINATION . COMPONENT stim2)
    
else()
    # Linux
    set(CPACK_PACKAGING_INSTALL_PREFIX "/usr/local")
    
    # Distro suffix for Debian packages
    if(NOT DEFINED DISTRO_SUFFIX)
        set(DISTRO_SUFFIX "")
    endif()
    
    # Normalize architecture name
    if(CMAKE_SYSTEM_PROCESSOR MATCHES "aarch64")
        set(PACKAGE_ARCH "arm64")
    elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "x86_64")
        set(PACKAGE_ARCH "amd64")
    else()
        set(PACKAGE_ARCH ${CMAKE_SYSTEM_PROCESSOR})
    endif()
    
    if(DISTRO_SUFFIX)
        set(CPACK_DEBIAN_FILE_NAME "${PROJECT_NAME}_${PROJECT_VERSION}_${PACKAGE_ARCH}_${DISTRO_SUFFIX}.deb")
    else()
        set(CPACK_DEBIAN_FILE_NAME DEB-DEFAULT)
    endif()
    
    # Common runtime deps (every stim2 build needs these).
    set(_STIM2_DEB_DEPS_BASE "zlib1g, libc6, libdecor-0-0, libegl1, libglx0, libopengl0, libwayland-client0, libwayland-cursor0, libwayland-egl1, libx11-6, libx11-xcb1, libxcursor1, libxext6, libxi6, libxinerama1, libxkbcommon0, libxrandr2, libxrender1, mesa-utils, libgl1-mesa-dri, libegl-mesa0, libopenal1, libfreetype6, curl, mpv")

    # Display-server deps differ by arch: arm64 (RPi etc.) boots stim2 under
    # cage/Wayland on tty1; amd64 still uses xinit + Xorg legacy. We don't
    # cross-list these because xinit/xserver-xorg-legacy aren't installable
    # on some RPi OS variants, and cage on a headless amd64 server is dead
    # weight.
    if(PACKAGE_ARCH STREQUAL "arm64")
        set(_STIM2_DEB_DEPS_DISPLAY "cage")
    else()
        set(_STIM2_DEB_DEPS_DISPLAY "xinit, xserver-xorg-legacy, x11-xserver-utils")
    endif()

    # No Tcl in Depends: the deb carries its own libtcl (see the RUNPATH note
    # above), since no distro packages Tcl 9.1.
    set(_STIM2_DEB_DEPS_TCL "")

    set(CPACK_DEBIAN_PACKAGE_DEPENDS "${_STIM2_DEB_DEPS_BASE}, ${_STIM2_DEB_DEPS_DISPLAY}${_STIM2_DEB_DEPS_TCL}")
    # replay and the stim2-render service: the dlsh interpreter runs
    # tools/replay and tools/render, ffmpeg writes their movies
    set(CPACK_DEBIAN_PACKAGE_RECOMMENDS "dlsh-interp, ffmpeg")
    # installing stim2-render (packaging/stim2-render) turns the service on
    set(CPACK_DEBIAN_PACKAGE_SUGGESTS "stim2-render")
    set(CPACK_DEBIAN_PACKAGE_CONTROL_EXTRA ${CMAKE_CURRENT_SOURCE_DIR}/dpkg/postinst)
    
    install(TARGETS stim2 DESTINATION "/usr/local/stim2")

    # The libtcl stim2 was linked against (see the RUNPATH note above).
    get_filename_component(_STIM2_TCL_REAL ${TCLLIB} REALPATH)
    install(FILES ${_STIM2_TCL_REAL} DESTINATION "/usr/local/stim2/lib")

    install(
	PROGRAMS start-stim2.sh
	DESTINATION "/usr/local/stim2"
	COMPONENT stim2
    )

    # The replay, render-server and live-mirror drivers (dlsh scripts) and
    # their shared frame-locked core; tools/mirror/install-mirror.sh sets a
    # box up as a mirror from them (docs/mirror.md). tools/dualhead is the
    # two-monitor desk rig (desktop + stim2 as two X screens of one GPU);
    # tools/dualhead/install-dualhead.sh, or the dserv bootstrap's deskrig
    # profile, sets it up (docs/dualhead.md). Nothing is enabled by the
    # package.
    install(
	DIRECTORY tools/lib tools/replay tools/render tools/mirror tools/dualhead
	DESTINATION "/usr/local/stim2/tools"
	USE_SOURCE_PERMISSIONS
	COMPONENT stim2
    )

    # Launcher for the Weston kiosk variant (stim2-weston.service)
    install(
	PROGRAMS scripts/stim2-kiosk.sh
	DESTINATION "/usr/local/stim2"
	COMPONENT stim2
    )

    # Add stimdlls
    file(GLOB STIMDLLS stimdlls/build/*.so)
    message("Adding STIMDLLS: ${STIMDLLS}")
    install(
        FILES ${STIMDLLS}
        DESTINATION "/usr/local/stim2/stimdlls"
        COMPONENT stim2
    )
    
    # Add shaders
    file(GLOB STIM_SHADERS shaders/*.glsl)
    message("Adding shaders: ${STIM_SHADERS}")
    install(
        FILES ${STIM_SHADERS}
        DESTINATION "/usr/local/stim2/shaders"
        COMPONENT stim2
    )
    # ... and the post-pass shaders (docs/shaderpass.md)
    install(DIRECTORY shaders/passes
        DESTINATION "/usr/local/stim2/shaders"
        FILES_MATCHING PATTERN "*.glsl"
    )
    
    # Add modules (Tcl modules for workspace system)
    message("Bundling modules from modules/")
    install(
        DIRECTORY modules/
        DESTINATION "/usr/local/stim2/modules"
        COMPONENT stim2
        FILES_MATCHING 
        PATTERN "*.tm"
    )
    
    # Add examples
    message("Bundling examples from examples/")
    install(
        DIRECTORY examples/
        DESTINATION "/usr/local/stim2/examples"
        COMPONENT stim2
        FILES_MATCHING 
        PATTERN "*.tcl"
        PATTERN "INDEX"
    )

    # Add assets
    message("Bundling assets from assets/")
    install(
        DIRECTORY assets/
        DESTINATION "/usr/local/stim2/assets"
        COMPONENT stim2
    )

    # Add local
    message("Bundling local from local/")
    install(
        DIRECTORY local/
        DESTINATION "/usr/local/stim2/local"
        COMPONENT stim2
    )
	
    # Add fonts
    message("Bundling fonts from fonts/")
    install(
        DIRECTORY fonts/
        DESTINATION "/usr/local/stim2/fonts"
        COMPONENT stim2
    )
    
    # Add www directory for WebSocket console (preserves subdirectories)
    message("Bundling web console from www/")
    install(
        DIRECTORY www/
        DESTINATION "/usr/local/stim2/www"
        COMPONENT stim2
        FILES_MATCHING 
        PATTERN "*.html"
        PATTERN "*.css"
        PATTERN "*.js"
    )
    
    # Add config
    set(CONFIG_SCRIPT config/linux.cfg)
    message("Bundling config script: ${CONFIG_SCRIPT}")
    install(
        FILES ${CONFIG_SCRIPT}
        DESTINATION /usr/local/stim2/config
        COMPONENT stim2
    )
    
    # Add systemd service
    set(SYSTEMD_SCRIPT systemd/stim2.service)
    set(SYSTEMD_SCRIPT_X11 systemd/stim2-x11.service)
    set(SYSTEMD_SCRIPT_WESTON systemd/stim2-weston.service)
    message("Bundling systemd services: ${SYSTEMD_SCRIPT}, ${SYSTEMD_SCRIPT_X11}, ${SYSTEMD_SCRIPT_WESTON}")

    # Weston kiosk config template (postinst seeds it to /etc/xdg/weston
    # on Mali-blob boards)
    install(
        FILES config/stim2-kiosk.ini
        DESTINATION "/usr/local/stim2/config"
        COMPONENT stim2
    )

    # Add stim2-agent service and components
    install(
        FILES systemd/stim2-agent.service
        DESTINATION "/usr/local/stim2/systemd"
        COMPONENT stim2
    )
    
    install(
        FILES config/components.json
        DESTINATION "/usr/local/stim2/config"
        COMPONENT stim2
    )

    # /etc/default/stim2 template (refresh rate etc. for start-stim2.sh);
    # postinst seeds it on the X11 flavor and never overwrites it
    install(
        FILES config/stim2.default
        DESTINATION "/usr/local/stim2/config"
        COMPONENT stim2
    )

    install(
        FILES ${SYSTEMD_SCRIPT} ${SYSTEMD_SCRIPT_X11} ${SYSTEMD_SCRIPT_WESTON}
        DESTINATION /usr/local/stim2/systemd
        COMPONENT stim2
    )

    # stim2-render: trial clips for dserv's trial viewer.  A package-owned
    # unit, so upgrades refresh it; installed but not enabled -- the
    # stim2-render package enables it (postinst restarts it on upgrade
    # where it runs)
    install(
        FILES systemd/stim2-render.service
        DESTINATION /usr/lib/systemd/system
        COMPONENT stim2
    )

    # udev rule backing the units' Wants=dev-dri-card0.device (postinst
    # installs it to /usr/lib/udev/rules.d)
    install(
        FILES systemd/99-drm-systemd-tag.rules
        DESTINATION /usr/local/stim2/systemd
        COMPONENT stim2
    )
endif()

include(CPack)
